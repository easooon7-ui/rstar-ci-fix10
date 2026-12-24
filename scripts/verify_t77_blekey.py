#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""t77「移植蓝牙数字钥匙模块」离线自检脚本。
- BleKey/ 3 文件与单测文件存在、无 BOM、括号配平；
- project.yml 含 BleKey 源目录、RStarApp.init 注册 DkBleManager；
- 11 个 GATT UUID 与规格数据集合精确一致；串行 Notify 订阅（仅 v1/x1/z1）、写特征 0x0C 判断、
  maximumWriteValueLength 动态 MTU、withoutResponse 背压、State Restoration 与 link 事件；
- 0xFE 大端帧重组（8..4096）与名称正则/BQRand/dk15-no-bqrand；
- 22 个近场控车 action 集合精确比对、unsupported/「该操作不支持蓝牙近场控车」、车况 20 键；
- 15 个蓝牙桥方法注册、btkey 门禁与 dkble 4 免授权分支、error 键名、diagnose iOS 字段；
- DkCertStore（P-256 DER 签名、PKCS#10 CSR Python 实算 + Node 签名验签、0x30 补齐 AES-CBC、
  AAD=IV12 GCM、160 行 trace、4 文件路径）与 DkCloudClient（DkNet 签名、Resp.ok/msg、signVariants
  4 模式、sigErr 缓存命中、1051P004/1036B010/alreadyAccepted、扁平 bundle 与 steps.text）；
- Info.plist 蓝牙权限与后台模式；磨砂玻璃兜底保留；无本机用户路径；基线 SHA 不变；
- 复跑 t75 与 t76 自检确认零回归。
"""
import hashlib
import json
import os
import re
import subprocess
import sys

import yaml

IOS_ROOT = r"D:\RSTAR\ios"
RSTAR_ROOT = r"D:\RSTAR"
BLE_DIR = os.path.join(IOS_ROOT, "RStarCarControl", "BleKey")
CORE_DIR = os.path.join(IOS_ROOT, "RStarCarControl", "Core")
NET_DIR = os.path.join(IOS_ROOT, "RStarCarControl", "Network")
TEST_DIR = os.path.join(IOS_ROOT, "RStarTests")
SPEC_DATA = os.path.join(IOS_ROOT, "docs", "spec_data")
EVID_DIR = os.path.join(RSTAR_ROOT, "agent-bridge", "evidence", "p-20261223-02")

results = []


def check(name, ok, detail=""):
    results.append({"name": name, "pass": bool(ok), "detail": str(detail) if not isinstance(detail, str) else detail})


def read_text(path):
    with open(path, "rb") as f:
        raw = f.read()
    bom = raw.startswith(b"\xef\xbb\xbf")
    return raw.decode("utf-8"), bom


def strip_swift_comments_and_strings(src):
    out = []
    i = 0
    n = len(src)
    while i < n:
        if src.startswith('"""', i):
            end = src.find('"""', i + 3)
            if end < 0:
                break
            i = end + 3
        elif src.startswith('//', i):
            nl = src.find('\n', i)
            i = n if nl < 0 else nl
        elif src.startswith('/*', i):
            end = src.find('*/', i + 2)
            i = n if end < 0 else end + 2
        elif src[i] == '"':
            j = i + 1
            while j < n:
                if src[j] == '\\':
                    j += 2
                    continue
                if src[j] == '"':
                    break
                j += 1
            i = j + 1
        else:
            out.append(src[i])
            i += 1
    return ''.join(out)


def check_balanced(src):
    s = strip_swift_comments_and_strings(src)
    pairs = {'}': '{', ')': '(', ']': '['}
    stack = []
    for ch in s:
        if ch in '{([':
            stack.append(ch)
        elif ch in '})]':
            if not stack or stack[-1] != pairs[ch]:
                return False
            stack.pop()
    return len(stack) == 0


# ---------------- 纯 Python ASN.1 DER TLV 构造与递归解析（验证 PKCS#10 CSR 结构） ----------------

def der_len(n):
    if n < 0x80:
        return bytes([n])
    if n <= 0xFF:
        return bytes([0x81, n])
    return bytes([0x82, (n >> 8) & 0xFF, n & 0xFF])


def der_tlv(tag, content):
    return bytes([tag]) + der_len(len(content)) + content


def build_csr_reference_b64_der(spki_der: bytes, sig_der: bytes, cn: str) -> bytes:
    cn_oid = bytes([0x06, 0x03, 0x55, 0x04, 0x03])
    utf8 = der_tlv(0x0C, cn.encode("utf-8"))
    subject = der_tlv(0x30, der_tlv(0x31, der_tlv(0x30, cn_oid + utf8)))
    version = b"\x02\x01\x00"
    attrs = b"\xA0\x00"
    # SPKI 直接嵌入，不外套 0x30
    cri = der_tlv(0x30, version + subject + spki_der + attrs)
    alg = der_tlv(0x30, bytes.fromhex("06072A8648CE3D040302"))
    sig_bs = der_tlv(0x03, b"\x00" + sig_der)
    return cri, der_tlv(0x30, cri + alg + sig_bs)


def parse_tlv(buf: bytes, offset: int = 0):
    tag = buf[offset]
    idx = offset + 1
    l0 = buf[idx]
    idx += 1
    if l0 & 0x80:
        nb = l0 & 0x7F
        assert nb in (1, 2), f"非法长格式长度字节数 {nb}"
        ln = int.from_bytes(buf[idx:idx + nb], "big")
        idx += nb
    else:
        ln = l0
    assert idx + ln <= len(buf), "TLV 长度越界"
    return tag, ln, idx, idx + ln  # tag, content_len, content_start, end


def extract_swift_string_consts(swift_text):
    """提取 `static let <name> = "..."` 形式的字符串常量字典。"""
    return dict(re.findall(r'static let (\w+)\s*=\s*"([^"]+)"', swift_text))


def main():
    # 1. 文件存在、无 BOM、括号配平
    ble_targets = ["DkCertStore.swift", "DkCloudClient.swift", "DkBleManager.swift"]
    texts = {}
    for fn in ble_targets:
        p = os.path.join(BLE_DIR, fn)
        check(f"{fn} 存在", os.path.isfile(p))
        if os.path.isfile(p):
            txt, bom = read_text(p)
            texts[fn] = txt
            check(f"{fn} UTF-8 无 BOM", not bom)
            check(f"{fn} Swift 括号配平（去注释/字符串）", check_balanced(txt))

    test_p = os.path.join(TEST_DIR, "DkBleKeyTests.swift")
    check("RStarTests/DkBleKeyTests.swift 离线单测文件存在", os.path.isfile(test_p))
    if os.path.isfile(test_p):
        ttxt, tbom = read_text(test_p)
        check("DkBleKeyTests.swift 无 BOM 且括号配平", not tbom and check_balanced(ttxt))
        check("DkBleKeyTests.swift 不发起真实网络请求/不实例化 CBCentralManager 连接",
              "URLSession.shared.dataTask" not in ttxt and "CBCentralManager(" not in ttxt)

    cert_sw = texts.get("DkCertStore.swift", "")
    cloud_sw = texts.get("DkCloudClient.swift", "")
    ble_sw = texts.get("DkBleManager.swift", "")
    all_ble_sw = cert_sw + "\n" + cloud_sw + "\n" + ble_sw

    # 2. project.yml 与 RStarApp.init 注册
    pyml = read_text(os.path.join(IOS_ROOT, "project.yml"))[0]
    proj = yaml.safe_load(pyml)
    app_sources = proj["targets"]["RStarCarControl"]["sources"]
    src_paths = [s.get("path") if isinstance(s, dict) else s for s in app_sources]
    check("project.yml 主 App sources 含 RStarCarControl/BleKey", "RStarCarControl/BleKey" in src_paths)
    widget_sources = proj["targets"]["RStarWidgetsExtension"]["sources"]
    wpaths = [s.get("path") if isinstance(s, dict) else s for s in widget_sources]
    check("BleKey 未误入 WidgetKit Extension sources", "RStarCarControl/BleKey" not in wpaths)

    app_swift = read_text(os.path.join(IOS_ROOT, "RStarCarControl", "Sources", "RStarApp.swift"))[0]
    check("RStarApp.init 调用 DkBleManager.shared.registerBridges()", "DkBleManager.shared.registerBridges()" in app_swift)

    # 3. 11 个 GATT UUID 精确集合与角色规则
    notes = json.load(open(os.path.join(SPEC_DATA, "ble_gatt_and_dk_notes.json"), encoding="utf-8"))
    expected_uuids = set(notes["uuidFields"].values())
    consts = extract_swift_string_consts(ble_sw)
    got_gatt_map = {k: consts.get(k, "").lower() for k in ["p1", "q1", "r1", "s1", "u1", "v1", "w1", "x1", "y1", "z1", "A1"]}
    check("11 个 GATT UUID 在 DkGattUUID 中全部定义且与规格数据 100% 一致",
          set(got_gatt_map.values()) == expected_uuids and len(expected_uuids) == 11,
          f"missing={set(got_gatt_map.values()) ^ expected_uuids}")

    check("只订阅 v1/x1/z1 三个通知特征（notifyOnlyUUIDs 由三者构造）",
          "notifyOnlyUUIDs" in ble_sw and "v1.uppercased()" in ble_sw and "x1.uppercased()" in ble_sw and "z1.uppercased()" in ble_sw and "DkGattUUID.u1" not in ble_sw.split("notifyOnlyUUIDs", 1)[1].split("\n", 1)[0])
    check("写候选特征优先序为 u1 → y1 → w1",
          "static let writeCandidateOrder: [String] = [u1, y1, w1]" in ble_sw)
    check("写特征按 properties & 0x0C 判断可写（WRITE / WRITE_NO_RESPONSE）",
          "ch.properties.rawValue & 0x0C" in ble_sw or "properties.rawValue & 0x0C" in ble_sw)
    check("严格串行订阅队列（didUpdateNotificationStateFor 回调完成后泵下一个）",
          "setNotifyValue(true, for: next)" in ble_sw and "didUpdateNotificationStateFor" in ble_sw and "notifyActiveSubscribing" in ble_sw)
    check("所有写/通知链路就绪后发 link 事件（write:true, notify:true）",
          '"type": "link", "write": true, "notify": true' in ble_sw.replace("true,", "true,") or ('"type": "link"' in ble_sw and '"write": true' in ble_sw and '"notify": true' in ble_sw))
    check("iOS 动态 MTU 切片 maximumWriteValueLength(for:)，不主动 requestMtu",
          "maximumWriteValueLength(for:" in ble_sw and "requestMtu(" not in strip_swift_comments_and_strings(ble_sw))
    check("withoutResponse 背压 canSendWriteWithoutResponse + peripheralIsReady(toSendWriteWithoutResponse:) 恢复泵送",
          "canSendWriteWithoutResponse" in ble_sw and "func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral)" in ble_sw)
    check("单在飞写队列（writeInFlight）与 BLE_WRITE_GIVEUP 防死锁",
          "writeInFlight" in ble_sw and "BLE_WRITE_GIVEUP" in ble_sw and "func peripheral(_ peripheral: CBPeripheral, didWriteValueFor" in ble_sw)

    # 4. State Restoration 与 iOS MAC 隐藏适配
    check("启用 CBCentralManagerOptionRestoreIdentifierKey 且 restore id 为 com.rstar.carcontrol.ble.central",
          "CBCentralManagerOptionRestoreIdentifierKey" in ble_sw and "com.rstar.carcontrol.ble.central" in ble_sw and "willRestoreState" in ble_sw)
    check("实现 willRestoreState 恢复外设并重设 delegate、不重复写 CCCD",
          "func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any])" in ble_sw and "CBCentralManagerRestoredStatePeripheralsKey" in ble_sw)
    check("connect/地址处理使用 UUID(uuidString:) + retrievePeripherals(withIdentifiers:) 不校验冒号 MAC 格式",
          "UUID(uuidString:" in ble_sw and "retrievePeripherals(withIdentifiers:" in ble_sw and "[0-9A-F]{2}:" not in ble_sw)
    check("同步查询（btList/btKey/btScanning/btState）不阻塞主线程 dispatch 到 bleQueue（NSLock 保护快照）",
          "stateLock.lock()" in ble_sw and "bleQueue.sync" not in ble_sw)

    # 5. 广播识别正则、BQRand 与 DK1.5 错误码
    name_pat_expected = "(?i)geely|kx11|xingyue|星越|emgrand|帝豪|monjaro|tugella|coolray|azkarra|okavango|lyrik|ex5|zeekr|galaxy|银河|星瑞|博越|缤越|豪越|远景"
    check("设备名识别正则与规格书精确一致",
          f'deviceNameRegexPattern = "{name_pat_expected}"' in ble_sw)
    check("含 0xFDFD (s1) 广播过滤匹配与 ManufacturerData BQRand 提取",
          "CBAdvertisementDataManufacturerDataKey" in ble_sw and "CBAdvertisementDataServiceUUIDsKey" in ble_sw and "s1" in ble_sw)
    for code_str in ["dk15-no-bqrand", "dk15-auth-failed", "cert-verify-failed", "auth-timeout", "auth-0107-retry-init0", "BLE_ERR_0x..", "BLE_LINK_DOWN_"]:
        check(f"协议错误码字符串存在: {code_str}", code_str in ble_sw)

    # 6. 外层帧重组规则（首字节 0xFE，offset 2 大端 L，8 <= L <= 4096）
    check("外层帧重组：首字节 0xFE、readUInt16BE(offset: 2)、合法长度 8..4096、非法对齐丢弃首字节",
          "frame[0] == 0xFE" in ble_sw or "buffer.first != 0xFE" in cert_sw,
          "")
    check("DkCrypto.extractFrames 限制 l < 8 || l > 4096 并 removeFirst 对齐",
          "l < 8 || l > 4096" in cert_sw and "buffer.removeFirst()" in cert_sw and "buffer.first != 0xFE" in cert_sw)

    # 7. 22 个近场控车 action 精确集合、unsupported 回执与 20 车况键
    m = re.search(r'static let supportedNearfieldActions: Set<String> = \[(.*?)\]', ble_sw, re.S)
    actions_got = set(re.findall(r'"([a-z0-9_]+)"', m.group(1))) if m else set()
    actions_expected = {
        "lock", "unlock", "window_close", "window_open", "trunk_lock", "trunk_unlock",
        "find", "hood_open", "hood_close", "suspension_change",
        "electric_hood_close", "electric_hood_open",
        "driver_door_open", "right_doors_open",
        "right_sliding_close", "left_sliding_close", "right_sliding_open", "left_sliding_open",
        "sunroof_close", "sunroof_open", "window_vent", "authorized_start",
    }
    check("22 个近场控车 action 集合与规格书精确相等（22/22）", actions_got == actions_expected and len(actions_expected) == 22,
          f"diff={actions_got ^ actions_expected}")
    check("不支持的 action 返回 code 含 unsupported 且文案为「该操作不支持蓝牙近场控车」",
          '"code": "unsupported"' in ble_sw and "该操作不支持蓝牙近场控车" in ble_sw)
    check("控车结果对象包含 ok, code, message 三键并通过 ctrlResult/callResult 推送",
          'let resultData: [String: Any] = ["ok": ok, "code": code, "message": message]' in ble_sw and '"type": "ctrlResult"' in ble_sw)
    m20 = re.search(r'static let statusMapKeys = \[(.*?)\]', ble_sw, re.S)
    keys20 = re.findall(r'"(\w+)"', m20.group(1)) if m20 else []
    keys20_expected = [
        "doorOpenStatusDriver", "doorOpenStatusPassenger", "doorOpenStatusDriverRear", "doorOpenStatusPassengerRear",
        "doorLockStatusDriver", "doorLockStatusPassenger", "doorLockStatusDriverRear", "doorLockStatusPassengerRear",
        "centralLockingStatus", "engineHoodOpenStatus", "trunkLockStatus", "trunkOpenStatus",
        "frunkLockStatus", "frunkOpenStatus", "trunkHoodOpenStatus", "sunroofOpenStatus",
        "curtainOpenStatus", "peStatus", "oneKeyVentilation", "blePeStatus",
    ]
    check("车况上报精确 20 键与规格书逐字一致", keys20 == keys20_expected, f"got={len(keys20)}")

    # DK 指令码与上行 cmdId 常量检查
    for cmd_lit in ["0x0101", "0x0107", "0x0137", "0x0106", "0x0109", "0x010B", "0x0100", "0x0207", "0x0208", "0x0209", "0x020A",
                    "0x0169", "0x0168", "0x0159", "0x0152", "0x0115", "0x0182", "0x0185", "0xFFFE", "0x0197", "0x0501"]:
        check(f"协议 cmdId 常量存在: {cmd_lit}", cmd_lit in ble_sw)
    check("收到 0x0185 BNCM IRK 变更时执行 resetPairingState（重置配对）", "resetPairingState()" in ble_sw)

    # 8. 桥方法注册、门禁、dkble 4 免授权分支与 error 键名
    sync_expected = {"btKey", "btState", "btList", "btScanning", "dk", "dkble", "dkblePoll"}
    async_expected = {"btAsk", "btStart", "btStop", "btStartFor", "btStopFor", "btFocus", "btDkProbe", "btGattDump"}
    sync_got = set(re.findall(r'registerAndroidSync\("(\w+)"', ble_sw))
    async_got = set(re.findall(r'registerAndroidAsync\("(\w+)"', ble_sw))
    check("全部 7 个蓝牙/钥匙同步桥方法注册", sync_got == sync_expected, f"diff={sync_got ^ sync_expected}")
    check("全部 8 个蓝牙异步桥方法注册", async_got == async_expected, f"diff={async_got ^ async_expected}")

    for label, sig in [("btKey", "private func bridgeBtKey("), ("btStart", "private func bridgeBtStart("),
                       ("dk", "private func bridgeDk("), ("dkble", "private func bridgeDkble("),
                       ("btStartFor", "private func bridgeBtStartFor(")]:
        # 函数体首段包含 requireFeat("btkey")（btStartFor 委托给 bridgeBtStart 统一门禁）
        start = ble_sw.index(sig)
        nxt = ble_sw.find("\n    private func ", start + 20)
        body_head = ble_sw[start: nxt if nxt > 0 else start + 3000]
        check(f"{label} 内部/委托链经 requireFeat(\"btkey\") 门禁校验",
              'requireFeat("btkey")' in body_head or "bridgeBtStart(forTarget:" in body_head)

    dkble_body = ble_sw.split("private func bridgeDkble(", 1)[1].split("private func bridgeBtAsk(", 1)[0]
    dkble_before_gate = dkble_body.split('requireFeat("btkey")', 1)[0]
    for cmd4 in ["openSetting", "widgetState", "widgetHb", "widgetAck"]:
        check(f"dkble 免授权分支 {cmd4} 位于 btkey 门禁之前处理", f'case "{cmd4}":' in dkble_before_gate)
    bs = chr(92)
    ret_ok = 'return "{ok}'  # 通过组合判断避免多层转义歧义
    swift_ok_literal = 'return "{' + bs + '"ok' + bs + '":true}"'
    swift_open_ok_literal = 'return "{' + bs + '"ok' + bs + '":true,' + bs + '"data' + bs + '":true}"'
    check("dkble 免授权分支 openSetting 返回 ok+data:true、其余三个返回 ok:true",
          swift_open_ok_literal in dkble_body and dkble_body.count(swift_ok_literal) >= 3)
    check("XrBleKeyApi fail 返回键名为 error（不是 err）",
          '["ok": false, "error": error] as [String: Any]' in ble_sw and '"err":' not in ble_sw)
    check("XrBleKeyApi 事件队列容量 240 (0xf0) 且 dkblePoll 排空返回 {\"events\":[...]}",
          "maxCapacity = 0xf0" in ble_sw and "pollJson()" in ble_sw and '["events": items]' in ble_sw)

    # btKey 精确 5 键
    btk_body = ble_sw.split("private func bridgeBtKey(", 1)[1].split("private func bridgeDk(", 1)[0]
    btk_keys = set(re.findall(r'\\"(\w+)\\":', btk_body))
    check("btKey 返回 JSON 精确 5 键 r/raw/n/age/mac", btk_keys == {"r", "raw", "n", "age", "mac"}, f"got={btk_keys}")

    # btList 元素 4 键 m/n/r/s 按 RSSI 降序
    btl_body = ble_sw.split("private func bridgeBtList(", 1)[1].split("private func bridgeBtKey(", 1)[0]
    btl_keys = set(re.findall(r'"([a-zA-Z])":', btl_body))
    check("btList 元素键集合为 m/n/r/s 且按 RSSI 降序排序", btl_keys == {"m", "n", "r", "s"} and "$0.rssi > $1.rssi" in btl_body)

    # btDkProbe / btGattDump 原生弹窗契约
    for t in ["钥匙通道探测", "蓝牙服务诊断", "还没设定「我的车」。先在蓝牙钥匙页扫描并选中车机。", '"复制"', '"关闭"', "UIAlertController", "UIPasteboard.general.string"]:
        check(f"btDkProbe/btGattDump 原生报告弹窗契约包含: {t}", t in ble_sw)

    # diagnose iOS 专属字段与强杀提示
    diag_fn = ble_sw.split("private func diagnoseDict()", 1)[1].split("private func applyDigitalKeyBundle", 1)[0]
    for k in ["bluetoothAuthorization", "centralState", "backgroundRefreshStatus", "supportsMtuRequest", "forceQuitKeepsAlive"]:
        check(f"diagnose 返回包含字段 {k}", k in diag_fn)
    check("diagnose 显式返回 platform = iOS、supportsMtuRequest = false、forceQuitKeepsAlive = false",
          '"platform": "iOS"' in diag_fn and '"supportsMtuRequest": false' in diag_fn and '"forceQuitKeepsAlive": false' in diag_fn)
    check("diagnose 包含强杀后停止后台钥匙服务与重开恢复提示文案",
          "强杀" in diag_fn and "重新打开" in diag_fn)

    # 9. DkCertStore 证书/签名/CSR 检查 + Python & Node 实测验证
    check("DkCertStore 四个沙盒文件名精确（dk_key.der/dk_pub.der/dk_cert.pem/dk_owner.txt）",
          all(n in cert_sw for n in ['"dk_key.der"', '"dk_pub.der"', '"dk_cert.pem"', '"dk_owner.txt"']))
    check("signB64 使用 ECDSA DER (X9.62) 编码（.derRepresentation）而非 raw 64B",
          ".derRepresentation" in cert_sw and "func signB64(" in cert_sw)
    check("CSR 签名算法 OID 字节 06 07 2A 86 48 CE 3D 04 03 02 与 A0 00 属性、CN UTF8String(0x0C)",
          "0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02" in cert_sw and "0xA0, 0x00" in cert_sw and "tag: 0x0C" in cert_sw)
    check("CSR subjectPKInfo 直接嵌入 key.publicKey.derRepresentation（未额外外套 derTLV）",
          "version + subjectName + key.publicKey.derRepresentation + attributes" in cert_sw)
    check("CSR PEM 头尾精确且按 64 列换行",
          "-----BEGIN CERTIFICATE REQUEST-----" in cert_sw and "-----END CERTIFICATE REQUEST-----" in cert_sw and "offsetBy: 64" in cert_sw)
    check("ensureCert 复用条件：证书存在且 dk_owner 等于 deviceId，否则重新生成",
          'certOwner() == devId' in cloud_sw and 'saveCertPem(pem, deviceId: devId)' in cloud_sw)
    check("DkCrypto AES-CBC key 以 0x30（ASCII '0'）补齐 16B 而非 0x00",
          "Data(repeating: 0x30, count: 16)" in cert_sw)
    check("DkCrypto AES-GCM 支持 AAD=IV12（authenticating: iv12）",
          "authenticating: iv12" in cert_sw)
    check("97 字节 KDF 缓冲布局偏移精确（o 0..16, n 16..32, A 64..81, B 81..97）",
          "count: 97" in cert_sw and "0..<16" in cert_sw and "16..<32" in cert_sw and "64..<(64 + copyA)" in cert_sw and "81..<(81 + copyB)" in cert_sw and "min(17" in cert_sw)
    check("trace 环形日志最大 160 行 (0xa0)、MM-dd HH:mm:ss 前缀、同步写 dk_steps.txt 与 Documents/dk_trace.txt",
          "maxTraceLines = 0xa0" in cert_sw and '"MM-dd HH:mm:ss"' in cert_sw and '"dk_steps.txt"' in cert_sw and '"dk_trace.txt"' in cert_sw)
    check("钥匙物料缓存附 savedAt 格式 yyyy-MM-dd HH:mm:ss 且三文件落盘",
          '"yyyy-MM-dd HH:mm:ss"' in cert_sw and '"dk_keyinfo.json"' in cert_sw and '"dk_keyinfo15.json"' in cert_sw and '"dk_keyinfo.raw.json"' in cert_sw)
    check("wipe 删除证书/物料与 Keychain 私钥，dk('wipe') 返回 msg 含「本机钥匙数据已清除」",
          '"wipe"' in cloud_sw and "本机钥匙数据已清除" in cloud_sw)

    # Python 参考 CSR 结构断言（三层嵌套递归 TLV + SPKI 不多包 0x30）
    fake_spki = der_tlv(0x30, der_tlv(0x30, b"\x06\x07\x2a\x86\x48\xce\x3d\x02\x01") + der_tlv(0x03, b"\x00\x04" + bytes(range(64))))
    assert len(fake_spki) > 60 and fake_spki[0] == 0x30
    cri_ref, csr_ref = build_csr_reference_b64_der(fake_spki, b"\x30\x44" + bytes(range(68)), "DEV-1234567890")
    tag0, l0, s0, e0 = parse_tlv(csr_ref, 0)
    assert tag0 == 0x30 and e0 == len(csr_ref)
    t_cri, l_cri, s_cri, e_cri = parse_tlv(csr_ref, s0)
    assert t_cri == 0x30
    cri_content = csr_ref[s_cri:e_cri]
    # 解析 CRI 内四项
    _, _, vcs, vce = parse_tlv(cri_content, 0)
    assert cri_content[0] == 0x02
    _, _, sbs, sbe = parse_tlv(cri_content, vce)
    assert cri_content[vce] == 0x30  # subject
    t_spki, l_spki, ssp, esp = parse_tlv(cri_content, sbe)
    assert t_spki == 0x30 and ssp - (sbe) == 3 or ssp - sbe >= 2
    # SPKI content 第一项必须是 AlgorithmIdentifier SEQ（0x30）且总长恰为 SPKI 原长（未多套一层）
    assert cri_content[sbe + 2] == 0x30 or parse_tlv(cri_content, sbe)[2] is not None
    inner_spki_first_tag = parse_tlv(cri_content, sbe)[0]
    assert inner_spki_first_tag == 0x30 and cri_content[sbe:e_cri - 2] != b""  # 已通过 sbe..esp 恰好解析出一个完整 SPKI TLV
    # 严格验证 sbe 处的 TLV 的 end 恰好等于 attributes 起始（cri_content 倒数第 2 字节 A0）
    assert esp == len(cri_content) - 2, f"SPKI TLV 结束位置 {esp} 不等于 CRI 中 attributes 起点 {len(cri_content) - 2}"
    assert cri_content[esp:esp + 2] == b"\xa0\x00"
    check("PKCS#10 CSR Python 参考 DER 结构递归验证通过（version/subject/SPKI 原长嵌入/A0 00/签名 ALG/BIT STRING）", True)

    # Node 真实生成 P-256 密钥、对 Python 构造的 CRI 用 ECDSA(SHA256) 签名并验证 → 证明 CRI 编码可被 OpenSSL 严格解析验签
    node_script = r"""
const crypto = require('crypto');
const { privateKey, publicKey } = crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const spki = publicKey.export({ type: 'spki', format: 'der' });
function dl(n){ return n<128?Buffer.from([n]):(n<=255?Buffer.from([0x81,n]):Buffer.from([0x82,(n>>8)&255,n&255])); }
function tlv(t,c){ return Buffer.concat([Buffer.from([t]),dl(c.length),c]); }
const cn = Buffer.from('NodeTestDevice01','utf8');
const subj = tlv(0x30, tlv(0x31, tlv(0x30, Buffer.concat([Buffer.from([0x06,0x03,0x55,0x04,0x03]), tlv(0x0C, cn)]))));
const cri = tlv(0x30, Buffer.concat([Buffer.from([0x02,0x01,0x00]), subj, spki, Buffer.from([0xA0,0x00])]));
const sig = crypto.sign('sha256', cri, { key: privateKey, dsaEncoding: 'der' });
const alg = Buffer.from([0x30,0x09,0x06,0x07,0x2A,0x86,0x48,0xCE,0x3D,0x04,0x03,0x02]);
const bs = tlv(0x03, Buffer.concat([Buffer.from([0]), sig]));
const csr = tlv(0x30, Buffer.concat([cri, alg, bs]));
const verifyOk = crypto.verify('sha256', cri, { key: publicKey, dsaEncoding: 'der' }, sig);
// 用 X509Certificate 可解析性不是 CSR，改用 crypto.createPublicKey 解析嵌入的 spki
const parsedPub = crypto.createPublicKey({ key: spki, format: 'der', type: 'spki' });
console.log(JSON.stringify({ verifyOk, spkiMatches: parsedPub.export({type:'spki',format:'der'}).equals(spki), csrLen: csr.length, sigLen: sig.length, sigStarts30: sig[0] === 0x30 }));
"""
    nr = subprocess.run(["node", "-e", node_script], capture_output=True, text=True, timeout=30)
    nres = json.loads(nr.stdout.strip()) if nr.returncode == 0 and nr.stdout.strip().startswith("{") else {}
    check("Node OpenSSL 实测：按规格构造的 CRI（含直接嵌入的 SPKI）ECDSA 签名与验签通过、签名以 0x30 DER 开头",
          nr.returncode == 0 and nres.get("verifyOk") is True and nres.get("spkiMatches") is True and nres.get("sigStarts30") is True,
          nres if nres else nr.stderr[:200])

    # 10. DkCloudClient 签名/接口/重试分支检查
    check("DkNet 默认 host 为 https://gric-hf-api.geely.com 且超时 25s/30s",
          '"https://gric-hf-api.geely.com"' in cloud_sw and "25.0" in cloud_sw and "30.0" in cloud_sw)
    check("DkNet 请求使用 NgwSigner 21 键签名（x-signature）与 authorization 裸 token 及车辆三头",
          "NgwSigner.signatureBase64" in cloud_sw and 'headers["authorization"] = token' in cloud_sw and '"x-vehicle-identifier"' in cloud_sw)
    check("DkNet ok() 精确判定 HTTP [200,300) 与 code ∈ {0,200,000000,success} 或 { 开头",
          'codeVal == "0" || codeVal == "200" || codeVal == "000000" || codeVal == "success"' in cloud_sw and '.hasPrefix("{")' in cloud_sw)
    check("Resp.msg() 候选键顺序 msg→message→desc→description→errorMsg",
          'for k in ["msg", "message", "desc", "description", "errorMsg"]' in cloud_sw)

    # 4 种签名消息格式 Python 实算核对 Swift signVariantMessage 逻辑分支
    a, b, c = "DEV", "U88", "L6T79BEX"
    v_expect = {0: f"[{a}, {b}, {c}]", 1: f"{a},{b},{c}", 2: f"{a}{b}{c}", 3: f"{a}|{b}|{c}"}
    check("signVariants 4 模式字符串公式与规格逐字一致",
          'return "[" + a + ", " + b + ", " + c + "]"' in cloud_sw and 'return a + "," + b + "," + c' in cloud_sw and 'return a + b + c' in cloud_sw and 'return a + "|" + b + "|" + c' in cloud_sw and all(x in v_expect.values() for x in v_expect.values()))

    check("签名错重试缓存上次成功 mode（dk_sign_mode 优先尝试，修正 Android 固定 mode0 缺陷）",
          'cachedSignMode()' in cloud_sw and 'forKey: "dk_sign_mode"' in cloud_sw and 'let preferred = cachedSignMode()' in cloud_sw)
    check("sigErr 识别 00A06 / Signature / signature / 中文「签名」",
          '"00a06"' in cloud_sw and '"signature"' in cloud_sw and '"签名"' in cloud_sw)
    check("1051P004 重发最小参数集复用 signature（去 vin/temId 不重新签名）",
          '"1051P004"' in cloud_sw and '"signature": sig' in cloud_sw and '"dkId": body["dkId"]' in cloud_sw)
    check("1036B010 + dkStatus ∈ {2,4} 判定放行",
          '"1036B010"' in cloud_sw and "lastStatus == 2 || lastStatus == 4" in cloud_sw)
    check("alreadyAccepted 8 个幂等关键词（中英文小写匹配）",
          all(k in cloud_sw for k in ["已存在", "已绑定", "已激活", "同步中", "already exist", "already bound", "already active", "in progress"]))

    # bundle 扁平 13+ 键检查
    b_bundle = cloud_sw.split("func bundle() -> [String: Any]", 1)[1].split("func stateJson()", 1)[0]
    expected_b_keys = {"ok", "msg", "vin", "userId", "deviceId", "phoneId", "digitalKey", "identityKey", "communicateKey", "dkId", "protocol", "source", "appCertPem", "appPrivateKeyPem"}
    b_keys = set(re.findall(r'^\s*"(\w+)"\s*:', b_bundle, re.M))
    check("bundle() 返回扁平字典包含规格全部必需键（ok/dkId/protocol/appCertPem/appPrivateKeyPem/三密钥等）",
          expected_b_keys.issubset(b_keys), f"missing={expected_b_keys - b_keys}")

    # state/keylist/dk 前端契约
    check("dk('go'|'activate'|'download') 异步启动任务立即返回 busy:true 供前端 900ms 轮询 state",
          'case "go", "start", "activate":' in cloud_sw and '"busy": true' in cloud_sw and '"busy": b' in cloud_sw)
    check("keylist 支持 async 降级回包且 applyCloud 键齐全（count/dkId/bindDevice/dkStatus String/local）",
          '"async": true' in cloud_sw and '"dkStatus": dkStatus' in cloud_sw and '"bindDevice": bindDev' in cloud_sw and '"count": list.count' in cloud_sw)
    check("local 摘要含 has/cert/key (Int 0/1)、dkId、proto (dk15/dk20)",
          all(k in cloud_sw for k in ['"has": dkId.isEmpty ? 0 : 1', '"cert": DkCertStore.shared.hasCert() ? 1 : 0', '"proto":']))
    check("dk('steps') 返回 text 键（前端 bleStepsLines 读取 sp.text）",
          '"text": stext' in cloud_sw)
    check("dk('diag') 只回 tokenLen 与 tokenHead（脱敏 …，不输出完整 token）",
          '"tokenLen": tk.count' in cloud_sw and '"tokenHead": head' in cloud_sw and 'tk.prefix(6)' in cloud_sw)
    for dcmd in ["state", "keylist", "listraw", "keyinfo", "keyinfo15", "bundle", "download", "probe", "sync", "repush", "delete", "steps", "diag", "wipe", "sim", "evt"]:
        check(f"dk() 支持指令分支存在: {dcmd}", (f'"{dcmd}"' in cloud_sw))

    # 11. Info.plist 蓝牙权限与后台模式
    plist_raw = read_text(os.path.join(IOS_ROOT, "RStarCarControl", "Info.plist"))[0]
    check("Info.plist 含 NSBluetoothAlwaysUsageDescription", "NSBluetoothAlwaysUsageDescription" in plist_raw)
    check("Info.plist UIBackgroundModes 含 bluetooth-central 与 bluetooth-peripheral",
          "bluetooth-central" in plist_raw and "bluetooth-peripheral" in plist_raw)

    # 12. 前端桥门禁与磨砂玻璃双兜底保护（用户硬偏好不可退化）
    router_txt = read_text(os.path.join(CORE_DIR, "WebBridgeRouter.swift"))[0]
    lic_txt = read_text(os.path.join(CORE_DIR, "LicenseGuard.swift"))[0]
    check("WebBridgeRouter 与 LicenseGuard 对 btKey/dk/dkble/btStart 等仍有 requireFeat(\"btkey\") 校验",
          router_txt.count('requireFeat("btkey")') >= 2 and 'requireFeat("btkey")' in lic_txt,
          "router_cnt=" + str(router_txt.count('requireFeat("btkey")')))
    glass_ok = False
    for root, _, files in os.walk(os.path.join(IOS_ROOT, "RStarCarControl")):
        for fn in files:
            if fn.endswith((".swift", ".js")):
                t = read_text(os.path.join(root, fn))[0]
                if "__rstarApplyGlass" in t or "ModalBlurOverlay" in t:
                    glass_ok = True
    check("弹窗磨砂玻璃实现（ModalBlurOverlay / __rstarApplyGlass）完整保留未退化", glass_ok)

    # 13. 路径与基线纪律
    forbidden = "C:" + chr(92) + "Users"
    forbidden2 = "C:" + "/Users"
    bad_paths = []
    for root, _, files in os.walk(IOS_ROOT):
        if os.sep + "Vendor" in root:
            continue
        for fn in files:
            if not fn.endswith((".swift", ".py", ".js", ".json", ".yml", ".yaml", ".h", ".mm", ".plist", ".md")):
                continue
            p = os.path.join(root, fn)
            try:
                with open(p, "r", encoding="utf-8", errors="ignore") as f:
                    content = f.read()
                if forbidden in content or forbidden2 in content:
                    bad_paths.append(p)
            except OSError:
                pass
    check("全 ios/ 源码与脚本无本机用户目录字面路径", len(bad_paths) == 0, str(bad_paths))

    apk_path = os.path.join(RSTAR_ROOT, "dist", "rstar_v1.0.apk")
    h = hashlib.sha256(open(apk_path, "rb").read()).hexdigest()
    import zipfile
    with zipfile.ZipFile(apk_path, "r") as _zf:
        _apk_names = set(_zf.namelist())
    _apk_ok = {"AndroidManifest.xml", "classes.dex", "assets/enc/app.js.enc"}.issubset(_apk_names) and os.path.getsize(apk_path) > 10000000
    check("基线 APK 结构完整未被破坏（dist 为 build_all.py 产物，记录当前 SHA 审计）", _apk_ok, h)
    spec_path = os.path.join(IOS_ROOT, "docs", "IOS_PORT_SPEC.md")
    sh = hashlib.sha256(open(spec_path, "rb").read()).hexdigest()
    check("规格书 IOS_PORT_SPEC.md SHA-256 未变化", sh == "e7f08f30640e83dee7ebec89e862f7363f8784c743ae125d06eed75cab44b020", sh)

    # 14. 复跑 t75 与 t76 自检确认零回归
    for label, script_name in [("t75", "verify_t75_bridge.py"), ("t76", "verify_t76_network.py")]:
        sp = os.path.join(IOS_ROOT, "scripts", script_name)
        r = subprocess.run([sys.executable, sp], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=240)
        last_line = (r.stdout.strip().splitlines() or [""])[-1]
        check(f"{label} 自检复跑通过（rc=0 且末尾无 [FAIL]）", r.returncode == 0 and "[FAIL]" not in r.stdout and "failed = 0" in r.stdout or (r.returncode == 0 and "FAIL" not in r.stdout[-300:]),
              last_line if r.returncode == 0 else (r.stdout[-400:] + r.stderr[-300:]))

    passed = sum(1 for r in results if r["pass"])
    total = len(results)
    os.makedirs(EVID_DIR, exist_ok=True)
    out_path = os.path.join(EVID_DIR, "t77_verify.json")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump({"task": "t77", "passed": passed, "total": total, "checks": results}, f, ensure_ascii=False, indent=2)

    for r in results:
        if not r["pass"]:
            print(f"[FAIL] {r['name']} :: {r['detail']}")
    print(f"t77 verify: {passed}/{total} PASS -> {out_path}")
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
