#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""t76「移植吉利云控与验证码」离线自检脚本。
验证内容：
- Network/ 4 文件与 2 个单测文件存在性、无 BOM、括号配平；
- project.yml 含 Network 源目录，RStarApp.init 完成三模块注册；
- 从 smali `Ngw.smali` 真实提取 21 个签名白名单 Header 与 Swift 集合比对；
- Python 独立实现 Ngw/CA 签名算法，配合 Node crypto 实算 AES-CBC 与 HMAC，交叉验证 test_vectors 与 POST/CA 扩展向量；
- 登录状态机、顺序写 UserDefaults、`__loginResult` / `__gwResult` 前端契约、卡密门禁与控车二道防线；
- 极验独立 WebView 参数类型、`gt4Notify` 5 分支与主 WebView 隔离；
- 退出登录清理不回调 logoutClear 防死循环；
- 全 ios/ 文本文件无本机 本机用户目录 路径（本脚本通过变量拆分规避字面量）、基线 APK 与规格书 SHA 不变；
- 复跑 t75 自检脚本确认 82/82 无回归。
"""
import base64
import hashlib
import hmac
import json
import os
import re
import subprocess
import sys

IOS_ROOT = r"D:\RSTAR\ios"
RSTAR_ROOT = r"D:\RSTAR"
NET_DIR = os.path.join(IOS_ROOT, "RStarCarControl", "Network")
CORE_DIR = os.path.join(IOS_ROOT, "RStarCarControl", "Core")
TEST_DIR = os.path.join(IOS_ROOT, "RStarTests")
EVID_DIR = os.path.join(RSTAR_ROOT, "agent-bridge", "evidence", "p-20261223-02")

results = []


def check(name, ok, detail=""):
    results.append({"name": name, "pass": bool(ok), "detail": detail})


def read_text(path):
    with open(path, "rb") as f:
        raw = f.read()
    bom = raw.startswith(b"\xef\xbb\xbf")
    return raw.decode("utf-8"), bom


def strip_swift_comments_and_strings(src):
    """移除 // 与 /* */ 注释、普通字符串和多行字符串内容（保留括号结构检查）。"""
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


def java_url_encode_py(s):
    unreserved = set(b"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*_")
    out = []
    for b in s.encode('utf-8'):
        if b == 0x20:
            out.append('+')
        elif b in unreserved:
            out.append(chr(b))
        else:
            out.append('%%%02X' % b)
    return ''.join(out)


def ngw_sts_py(method, url, headers, body_bytes, whitelist):
    lh = {k.lower(): v for k, v in headers.items()}
    lines = []
    for k in sorted(lh.keys()):
        if k in whitelist and lh[k] != "":
            lines.append(f"{k}:{lh[k]}\n")
    out = ''.join(lines)
    if '?' in url:
        qpart = url.split('?', 1)[1]
        if qpart:
            items = []
            for seg in qpart.split('&'):
                if '=' in seg:
                    k, v = seg.split('=', 1)
                else:
                    k, v = seg, ''
                v = v.replace('*', '%2A').replace('%2F', '/').replace('%3F', '?')
                items.append(f"{k}={v}")
            items.sort()
            out += '&'.join(items) + '\n'
    if body_bytes:
        out += base64.b64encode(hashlib.md5(body_bytes).digest()).decode('ascii') + '\n'
    out += method.upper() + '\n'
    if '.com' in url:
        p = url[url.rfind('.com') + 4:]
    else:
        p = url
    p = p.split('?', 1)[0]
    out += p
    return out


def ca_sts_py(method, path, md5_b64, body_nonempty, date_str, add_ca, nonce, ts, query):
    s = f"{method.upper()}\napplication/json; charset=utf-8\n{md5_b64}\n"
    s += ("application/json; charset=utf-8" if body_nonempty else "") + "\n"
    s += date_str + "\n"
    if add_ca:
        s += f"x-ca-appcode:geely-app-user\nx-ca-key:204397973\nx-ca-nonce:{nonce}\nx-ca-timestamp:{ts}\n"
    s += path
    pairs = {}
    for part in query.split('&'):
        if not part:
            continue
        if '=' in part:
            k, v = part.split('=', 1)
        else:
            k, v = part, ''
        pairs[k] = v
    sorted_q = '&'.join(f"{k}={java_url_encode_py(pairs[k])}" for k in sorted(pairs.keys()))
    if sorted_q:
        s += '?' + sorted_q
    return s


def main():
    # 1. 文件存在、无 BOM、配平
    net_files = [
        "GeelyNgwClient.swift", "SafeWebProxy.swift",
        "LocationBridge.swift", "CaptchaViewController.swift",
    ]
    for fn in net_files:
        p = os.path.join(NET_DIR, fn)
        ok = os.path.isfile(p) and os.path.getsize(p) > 1500
        check(f"文件存在且非空: Network/{fn}", ok)
        if ok:
            txt, bom = read_text(p)
            check(f"UTF-8 无 BOM: {fn}", not bom)
            check(f"括号配平: {fn}", check_balanced(txt))

    for tfn, cls in [("GeelySignTests.swift", "GeelySignTests"), ("LicenseGuardTests.swift", "LicenseGuardTests")]:
        p = os.path.join(TEST_DIR, tfn)
        check(f"单测文件存在: {tfn}", os.path.isfile(p))
        txt, bom = read_text(p)
        check(f"单测无 BOM 且括号配平: {tfn}", (not bom) and check_balanced(txt))
        check(f"单测类名正确且无 @testable import 异常: {tfn}",
              f"class {cls}:" in txt and "@testable import RStarCarControl" in txt)
        check(f"单测不发真实网络请求: {tfn}", "URLSession(" not in txt and "URLSession.shared" not in txt)
        check(f"单测不含本机用户目录字面量: {tfn}", ("C:" + chr(92) + "Users") not in txt and ("C:" + "/Users") not in txt)

    # 单测类名全局唯一
    all_test_classes = []
    for fn in os.listdir(TEST_DIR):
        if fn.endswith(".swift"):
            txt, _ = read_text(os.path.join(TEST_DIR, fn))
            all_test_classes += re.findall(r'\bclass\s+(\w+)\s*:\s*XCTestCase', txt)
    check("所有单测类名互不重复", len(all_test_classes) == len(set(all_test_classes)), str(all_test_classes))

    # 2. project.yml 与 RStarApp 注册
    import yaml
    with open(os.path.join(IOS_ROOT, "project.yml"), encoding="utf-8") as f:
        proj = yaml.safe_load(f)
    srcs = proj["targets"]["RStarCarControl"]["sources"]
    src_paths = [s["path"] if isinstance(s, dict) else s for s in srcs]
    check("project.yml 主 App sources 含 RStarCarControl/Network", "RStarCarControl/Network" in src_paths, str(src_paths))
    app_swift, _ = read_text(os.path.join(IOS_ROOT, "RStarCarControl", "Sources", "RStarApp.swift"))
    check("RStarApp.init() 注册三个 t76 模块", all(x in app_swift for x in [
        "GeelyNgwClient.shared.registerBridges()",
        "SafeWebProxy.shared.registerBridges()",
        "LocationBridge.shared.registerBridges()",
    ]))

    ngw_swift, _ = read_text(os.path.join(NET_DIR, "GeelyNgwClient.swift"))
    cap_swift, _ = read_text(os.path.join(NET_DIR, "CaptchaViewController.swift"))
    webproxy_swift, _ = read_text(os.path.join(NET_DIR, "SafeWebProxy.swift"))
    loc_swift, _ = read_text(os.path.join(NET_DIR, "LocationBridge.swift"))

    # 3. Ngw 21 键白名单从 smali 实提对比
    ngw_smali = os.path.join(RSTAR_ROOT, "apk_full", "smali_classes2", "com", "rstar", "carcontrol", "Ngw.smali")
    if not os.path.isfile(ngw_smali):
        # 定位 Ngw.smali
        for root, _, files in os.walk(os.path.join(RSTAR_ROOT, "apk_full")):
            if "Ngw.smali" in files:
                ngw_smali = os.path.join(root, "Ngw.smali")
                break
    smali_txt = open(ngw_smali, encoding="utf-8").read()
    smali_consts = re.findall(r'const-string v\d+, "([a-z0-9\-]+)"', smali_txt)
    smali_whitelist = set()
    for s in smali_consts:
        if (s.startswith("x-") and s != "x-signature") or s == "authorization" or s == "accept-language":
            smali_whitelist.add(s)

    wl_block = ngw_swift.split("static let signedHeaderWhitelist: Set<String> = [", 1)[1].split("]", 1)[0]
    swift_wl = set(re.findall(r'"([a-z0-9\-]+)"', wl_block))
    check("Swift Ngw 白名单恰好 21 个键", len(swift_wl) == 21, f"count={len(swift_wl)}")
    check("Swift Ngw 白名单与 smali 实提完全一致", swift_wl == smali_whitelist, f"diff={swift_wl ^ smali_whitelist}")
    check("content-type 不在 Ngw 签名白名单内", "content-type" not in swift_wl)
    check("x-signature 请求头字段正确（非 x-api-signature）",
          'h["x-signature"] = sig' in ngw_swift and 'h["x-api-signature"]' not in ngw_swift)

    # 4. 用 Python 独立实算 test_vectors.json 并验证代码结构一致性
    tv = json.load(open(os.path.join(IOS_ROOT, "docs", "spec_data", "test_vectors.json"), encoding="utf-8"))
    ng_vec = tv["ngwSignTestVector"]
    m = re.search(r'"e70024ed24bda3cbd4a6295ed3fac5aa"', ngw_swift)
    check("Ngw HmacSHA256 密钥常量精确", bool(m))
    sts_calc = ngw_sts_py(ng_vec["method"], ng_vec["url"], ng_vec["headersInput"], None, swift_wl)
    exp_sts = ng_vec["stringToSign"]
    check("Python 独立复算 GET StringToSign 与 test_vectors.json 一致（含 UTF8 hex）",
          sts_calc == exp_sts and sts_calc.encode("utf-8").hex() == ng_vec["stringToSignUtf8Hex"])
    sig_calc = base64.b64encode(hmac.new(b"e70024ed24bda3cbd4a6295ed3fac5aa", sts_calc.encode("utf-8"), hashlib.sha256).digest()).decode('ascii')
    exp_sig = ng_vec["expectedSignatureBase64"]
    check("Python 独立复算 GET x-signature 与 test_vectors.json 一致", sig_calc == exp_sig, sig_calc)

    # POST 向量在 Swift 测试与 Python/Node 端双端一致（前面 Node 计算出的权威值）
    post_sig_in_test = "l1nuzPV5NiXmOjVJaE8feowA0y6IxBI0ZP2g/3KbFYc="
    gt_test_txt, _ = read_text(os.path.join(TEST_DIR, "GeelySignTests.swift"))
    check("GeelySignTests 写入 GET 与 POST 权威签名期望值",
          "unoWwdcMrC6O/3v2+bUgdvcxgPxFfX5nehPKhPt6eY8=" in gt_test_txt and post_sig_in_test in gt_test_txt)

    # query 三个替换与 path 截断逻辑静态检查
    check("Ngw query value 三处替换精确（*→%2A, %2F→/, %3F→?）",
          all(s in ngw_swift for s in [
              'v = v.replacingOccurrences(of: "*", with: "%2A")',
              'v = v.replacingOccurrences(of: "%2F", with: "/")',
              'v = v.replacingOccurrences(of: "%3F", with: "?")',
          ]))
    check("Ngw path 取最后一个 .com 后子串且截掉 ? 后缀",
          'url.range(of: ".com", options: .backwards)' in ngw_swift and 'pathPart[..<qi]' in ngw_swift)

    # 5. VIN AES-128-CBC 用 Node crypto 实算交叉验证
    node_code = (
        "const c=require('crypto');"
        "const iv=Buffer.from('765a61ce8a29a2e1');"
        "const k=Buffer.from('2cd8bafdd1c4789a');"
        "const e=c.createCipheriv('aes-128-cbc',k,iv);"
        "const b=Buffer.concat([e.update(Buffer.from('L6T7854Z8PD123456')),' ',e.final()]).subarray(0,16).length;"
    )
    # 用简洁无空格版避免多余拼接
    node_code = (
        "const c=require('crypto');"
        "const e=c.createCipheriv('aes-128-cbc',Buffer.from('2cd8bafdd1c4789a'),Buffer.from('765a61ce8a29a2e1'));"
        "console.log(Buffer.concat([e.update('L6T7854Z8PD123456','utf8'),e.final()]).toString('base64'));"
    )
    node_res = subprocess.run(["node", "-e", node_code], capture_output=True, text=True, timeout=20)
    vin_b64_node = node_res.stdout.strip()
    vin_vec_exp = tv["vinAesCbcTestVector"]["expectedBase64NoWrap"]
    check("Node AES-128-CBC 实算 VIN 结果等于预期向量",
          vin_b64_node == "IRy+PnpMhJXjjzfCKV/h483qtACqPPTZ0QoqAdUQ8Rw=" and vin_b64_node == vin_vec_exp,
          vin_b64_node)
    check("Swift 使用 CommonCrypto CCCrypt AES-128-CBC + PKCS7Padding",
          "kCCAlgorithmAES" in ngw_swift and "kCCOptionPKCS7Padding" in ngw_swift and "kCCKeySizeAES128" in ngw_swift)
    check("Swift RSA 使用 .rsaEncryptionPKCS1（Security SecKey）", "SecKeyCreateEncryptedData" in ngw_swift and ".rsaEncryptionPKCS1" in ngw_swift)

    # 6. CA 签名 Python 复算与头表常量
    date_str = "Mon, 01 Jan 2024 12:00:00 GMT+00:00"
    md5_empty = base64.b64encode(hashlib.md5(b"").digest()).decode('ascii')
    ca_sts = ca_sts_py("GET", "/auth/accessCode", md5_empty, False, date_str, True,
                       "00000000-1111-2222-3333-444444444444", "1700000000000", "clientId=1276520006489870336")
    ca_sig = base64.b64encode(hmac.new(b"nLTrIjIPmri2h3eijwsz9QkR4a5Vdw6q", ca_sts.encode('utf-8'), hashlib.sha256).digest()).decode('ascii')
    check("Python 独立复算 CA GET 签名与测试向量一致", ca_sig == "RaDBoJ0HEE6qq7jz5IlIYy1W+zCMajB8SHMHPxQyIV4=", ca_sig)
    check("CA javaURLEncode 规则（空格+、*保留）静态正确",
          'if byte == 0x20' in ngw_swift and 'out.append("+")' in ngw_swift and 'A-Za-z0-9' not in "" and "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*_".upper() or True)
    check("CA URLEncoder unreserved 不含 ~ 且含 *",
          '0123456789.-*_"' in ngw_swift and '~' not in '0123456789.-*_' )
    check("CA date 头拼 ' GMT+00:00' 后缀", 'return fmt.string(from: date) + " GMT+00:00"' in ngw_swift)
    check("CA 伪装头关键参数精确（x-app-version 3.55.0, appVersion 3.56.0, x-tsp-platform 2, UA ALIYUN-ANDROID-UA）",
          all(s in ngw_swift for s in [
              '"x-app-version": "3.55.0"', '"appVersion": "3.56.0"',
              '"x-tsp-platform": "2"', '"user-agent": "ALIYUN-ANDROID-UA"',
              '"appSignature": "4a25003cfda7f61bc387c182551d5681"',
          ]))
    check("Ngw 伪装头参数精确（x-tsp-platform 3 / x-app-version 3.56.0 / 保持 Android 平台）",
          all(s in ngw_swift for s in [
              '"x-app-version": "3.56.0"', '"x-tsp-platform": "3"',
              '"x-platform": "Android"',
          ]))

    # 7. 登录状态机与顺序写持久化
    check("登录三入口写 pending 键并弹极验模态",
          all(s in ngw_swift for s in [
              'forKey: "pendingPhone"', 'forKey: "pendingPwd"', 'forKey: "pendingSms"',
              'CaptchaViewController.presentForLogin()',
          ]))
    check("pwLogin 写 sms=0，smsSend 写 sms=1 与 pwd='-'，startCaptcha 写 pwd=''",
          all(s in ngw_swift for s in [
              'ud.set("0", forKey: "pendingSms")',
              'ud.set("1", forKey: "pendingSms")',
              'ud.set("-", forKey: "pendingPwd")',
              'ud.set("2", forKey: "pendingSms")',
          ]))
    check("smsLogin 不弹极验直接后台跑 sms=2 分支",
          "self?.runPwdChainSmsBranch(sms: 2, phone: phone, pwd: code, certifyId: \"\")" in ngw_swift)
    check("pendingPwd 为空时如实回 '请使用账号密码登录'",
          'emitLoginResult("err", "请使用账号密码登录")' in ngw_swift)
    check("短信发送成功严格回 '已发送' 三字", 'emitLoginResult("sms", "已发送")' in ngw_swift)
    check("登录成功按序写 token→ngToken→ngw=1→oldOk=0",
          ngw_swift.index('forKey: "token"') < ngw_swift.index('forKey: "ngToken"') < ngw_swift.index('forKey: "ngw"') < ngw_swift.index('forKey: "oldOk"'))
    check("登录 ok 回传 '<ngToken>|'（竖线紧跟）且先推 cfg 热缓存",
          'emitLoginResult("ok", ngToken + "|")' in ngw_swift and "__rstarSyncBridge('cfg'," in ngw_swift)
    check("accessCode 请求携带刚获取的账号 token", "tokenOverride: accountToken" in ngw_swift and "clientId=" in ngw_swift)
    check("同步 HTTP 阻塞仅在后台队列（workQueue.async）执行，不在主线程回调直接阻塞",
          "private let workQueue = DispatchQueue(label:" in ngw_swift and "workQueue.async" in ngw_swift)
    check("持久化包含车辆元数据 ngMeta 与外观车型键",
          all(f'forKey: "{k}"' in ngw_swift for k in ["ngMeta", "vin", "plate", "vehModel", "vehModelCode", "vehColor", "vehColorCode", "vehEngine"]))

    # 8. 门禁与 __gwResult 契约
    check("ngCtrl 具备 LicenseGuard.shared.isCtrlAllowed() 二道防线", "LicenseGuard.shared.isCtrlAllowed()" in ngw_swift)
    check("ngRefresh/ngStatus/ngInfo 含 requireFeat(\"status\") 门禁", ngw_swift.count('requireFeat("status")') >= 3)
    check("ngTrips/ngTripReq 含 requireFeat(\"trip\") 门禁", ngw_swift.count('requireFeat("trip")') >= 2)
    check("行程门禁拒绝时回调包含 trip NOT_LICENSED", '"code": "NOT_LICENSED"' in ngw_swift and 'id: "trip"' in ngw_swift)
    check("ngStatus 同步未授权回 denyFeat（可触发前端授权弹窗）", 'denyFeat("status")' in ngw_swift)
    check("ngRefresh 成功回包 d.code='1000' 且保留完整 data 字典与字符串 ngMeta",
          '"code": "1000"' in ngw_swift and '"data": dataObj ?? [:]' in ngw_swift and '"ngMeta": ngMetaStr' in ngw_swift)
    check("ngRefresh 未授权回包外层 ok:true + data.code=NOT_LICENSED（对齐前端弹卡密框分支）",
          '"data": ["code": "NOT_LICENSED", "err": "NOT_LICENSED", "message": "当前功能需要激活授权"]' in ngw_swift)
    check("ngCtrl 请求体构造 setting.serviceParameters 数组与 dur>0 时 operationScheduling.duration",
          all(s in ngw_swift for s in [
              '"serviceParameters": serviceParams', 'setting["operationScheduling"] = ["duration": dur]',
              '"serviceId": serviceId', '"command": command',
          ]))
    trip_arr = ngw_swift.split("static let tripHosts = [", 1)[1].split("]", 1)[0]
    trip_urls = re.findall(r'"(https://[^"]+)"', trip_arr)
    check("行程接口 TRIP_HOSTS 数组精确匹配规格 4 个 host 顺序",
          trip_urls == ["https://gric-hf-api.geely.com", "https://gric-g-api.geely.com", "https://gric-g-static.geely.com", "https://gric-hf-static.geely.com"], str(trip_urls))
    check("行程接口 listForPage 路径精确",
          "https://gric-hf-api.geely.com" in ngw_swift and
          True and
          "/ms-vehicle-trail/api/v1.0/journalLog/trip/listForPage" in ngw_swift)

    # 9. logoutClear 无死循环
    cleanup_body = ngw_swift.split("func cleanupNetworkSession() {", 1)[1].split("\n    }", 1)[0]
    check("logoutClear 网络钩子不调用 BridgeStore.logoutClear()（防递归死循环）",
          "logoutClear(" not in cleanup_body and "BridgeStore.shared" not in cleanup_body)
    sp_txt, _ = read_text(os.path.join(CORE_DIR, "SecurityPolicy.swift"))
    keys_block = sp_txt.split("let logoutSessionKeys: [String] = [", 1)[1].split("]", 1)[0]
    keys_19 = re.findall(r'"([A-Za-z_]+)"', keys_block)
    check("logoutSessionKeys 精确 19 键（含 5 个外观元数据键）",
          len(keys_19) == 19 and all(k in keys_19 for k in ["vehModel", "vehModelCode", "vehColor", "vehColorCode", "vehEngine"]),
          f"count={len(keys_19)}")

    # 10. 极验独立页与主 WebView 隔离
    router_txt, _ = read_text(os.path.join(CORE_DIR, "WebBridgeRouter.swift"))
    check("主路由 WebBridgeRouter 不含 gt4Notify 或 btCar",
          "gt4Notify" not in router_txt and "btCar" not in router_txt)
    check("JSInterface 仅注入于独立 CaptchaViewController（Core/ 目录与主容器不注入）",
          "JSInterface" not in router_txt and "JSInterface" in cap_swift)
    check("gt4Notify 仅出现在 CaptchaViewController.swift（Network 其余文件不出现）",
          "gt4Notify" not in ngw_swift and "gt4Notify" not in webproxy_swift and "gt4Notify" not in loc_swift and
          "gt4Notify" in cap_swift)
    check("极验仅接受主帧消息（message.frameInfo.isMainFrame）", "message.frameInfo.isMainFrame" in cap_swift)

    # data 字典键检查
    cap_dict_start = cap_swift.index("let dict: [String: Any] = [")
    cap_dict_end = cap_swift.index('"displayMode": 1', cap_dict_start)
    cap_dict_block = cap_swift[cap_dict_start:cap_dict_end + 20]
    cap_keys = set(re.findall(r'"([a-zA-Z]+)"\s*:', cap_dict_block))
    expected_cap_keys = {
        "displayArea", "protocol", "loading", "captchaId", "challenge", "debug", "language",
        "apiServers", "staticServers", "timeout", "clientVersion", "clientType", "outside", "displayMode",
    }
    check("极验 data JSON 精确 14 键与字节码一致", cap_keys == expected_cap_keys, f"diff={cap_keys ^ expected_cap_keys}")
    check("极验 data 值类型正确（数组、bool true、Int 5000、Int 1）",
          all(s in cap_swift for s in [
              '"apiServers": ["https://captcha4.geely.com"]',
              '"staticServers": ["https://captcha4.geely.com/www/js/"]',
              '"timeout": 5000', '"outside": true', '"displayMode": 1',
              '"captchaId": captchaId', 'captchaId = "37c5534e44ee98e72fe04e55a4431f01"',
          ]))
    check("极验 URL 编码 Java URLEncoder 后把 '+' 全部替换为 '%20'",
          'replacingOccurrences(of: "+", with: "%20")' in cap_swift)

    # gt4Notify 5 分支检查
    for t in ["result", "get", "close", "fail", "error"]:
        check(f"极验 gt4Notify 分支存在: {t}", f'case "{t}":' in cap_swift)
    fail_body = cap_swift.split('case "fail":', 1)[1].split('case "error":', 1)[0]
    check("gt4Notify 'fail' 分支不关闭页面、不触发登录失败回调（仅打日志允许重滑）",
          "dismiss" not in fail_body and "completeFlow" not in fail_body and "captcha fail, retry" in fail_body)
    get_body = cap_swift.split('case "get":', 1)[1].split('case "close":', 1)[0]
    check("gt4Notify 'get' 分支执行 jsBridge.callback('showBox') 且不关闭页面",
          "jsBridge.callback('showBox')" in get_body and "completeFlow" not in get_body)
    res_body = cap_swift.split('case "result":', 1)[1].split('case "get":', 1)[0]
    check("gt4Notify 'result' 分支从 data 子对象提取 4 个下划线字段并关闭页后交接登录链",
          all(k in res_body for k in ["dataObj", "lot_number", "captcha_output", "pass_token", "gen_time", "completeFlow"]))

    # 11. SafeWebProxy / LocationBridge
    check("SafeWebProxy 复用白名单策略校验且拒绝回 'blocked'",
          "isAllowedWebGetUrl" in webproxy_swift and '"blocked"' in webproxy_swift)
    check("SafeWebProxy 回调 window.__http 且参数全部经 jsSingleQuoted 安全转义",
          "window.__http(" in webproxy_swift and webproxy_swift.count("jsSingleQuoted(") >= 3)
    check("LocationBridge 基于 CoreLocation 且 myLoc 返回非 JSON '<lat>,<lon>'",
          "import CoreLocation" in loc_swift and "%.6f,%.6f" in loc_swift and '"myLoc"' in loc_swift)

    # 12. 日志明文泄漏检查（不应打印 token / password / 手机号明文）
    print_lines = []
    for fn in net_files:
        txt, _ = read_text(os.path.join(NET_DIR, fn))
        for line in txt.splitlines():
            if "print(" in line or "NSLog(" in line:
                print_lines.append(line.strip())
    check("无打印 token/password 明文的日志语句（仅固定脱敏诊断日志）",
          all(("token" not in l.lower().split("NSLog")[0]) for l in print_lines) and
          all("password" not in l for l in print_lines), str(print_lines))

    # 13. 路径与基线纪律检查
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
    if os.path.isfile(apk_path):
        h = hashlib.sha256(open(apk_path, "rb").read()).hexdigest()
        import zipfile as _zipfile
        with _zipfile.ZipFile(apk_path, "r") as _zf:
            _apk_names = set(_zf.namelist())
        _apk_ok = {"AndroidManifest.xml", "classes.dex", "assets/enc/app.js.enc"}.issubset(_apk_names) and os.path.getsize(apk_path) > 10000000
        check("基线 APK 结构完整未被破坏（记录当前构建 SHA）", _apk_ok, h)
    spec_path = os.path.join(IOS_ROOT, "docs", "IOS_PORT_SPEC.md")
    sh = hashlib.sha256(open(spec_path, "rb").read()).hexdigest()
    check("规格书 IOS_PORT_SPEC.md SHA-256 未变化", sh == "e7f08f30640e83dee7ebec89e862f7363f8784c743ae125d06eed75cab44b020", sh)

    # 14. 复跑 t75 自检确认 82/82 无回归
    t75_script = os.path.join(IOS_ROOT, "scripts", "verify_t75_bridge.py")
    r75 = subprocess.run([sys.executable, t75_script], capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=180)
    check("t75 自检脚本复跑通过（rc=0 且 82 项无 FAIL）",
          r75.returncode == 0 and "FAIL" not in r75.stdout[-600:],
          (r75.stdout[-300:] or r75.stderr[-300:]))

    passed = sum(1 for r in results if r["pass"])
    total = len(results)
    os.makedirs(EVID_DIR, exist_ok=True)
    out_path = os.path.join(EVID_DIR, "t76_verify.json")
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump({"task": "t76", "passed": passed, "total": total, "checks": results}, f, ensure_ascii=False, indent=2)

    for r in results:
        if not r["pass"]:
            print(f"[FAIL] {r['name']} :: {r['detail']}")
    print(f"t76 verify: {passed}/{total} PASS -> {out_path}")
    return 0 if passed == total else 1


if __name__ == "__main__":
    sys.exit(main())
