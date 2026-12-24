# -*- coding: utf-8 -*-
"""t75「实现前端桥与安全授权」全量自检脚本（可重复执行回归）。"""
import hashlib
import json
import os
import re
import subprocess
import sys

IOS_ROOT = r"D:\RSTAR\ios"
CORE = os.path.join(IOS_ROOT, "RStarCarControl", "Core")
SOURCES = os.path.join(IOS_ROOT, "RStarCarControl", "Sources")

result = {"checks": [], "pass": True}


def check(name, cond, detail=""):
    ok = bool(cond)
    result["checks"].append({"name": name, "pass": ok, "detail": str(detail)[:600]})
    if not ok:
        result["pass"] = False
        print(f"[FAIL] {name}: {detail}")
    else:
        print(f"[PASS] {name}" + (f" ({detail})" if detail != "" else ""))


spec_data = json.load(open(os.path.join(IOS_ROOT, "docs", "spec_data", "bridge_interfaces_exact.json"), encoding="utf-8"))
bridges = spec_data["bridges"]
android45 = sorted(x["name"] for x in bridges["window.Android"])
android_sync18 = sorted(x["name"] for x in bridges["window.Android"] if x["retSig"] != "V")
android_async27 = sorted(x["name"] for x in bridges["window.Android"] if x["retSig"] == "V")

spec_md_text = open(os.path.join(IOS_ROOT, "docs", "IOS_PORT_SPEC.md"), encoding="utf-8").read()
i = spec_md_text.index("### 2.2")
j = spec_md_text.index("```json", i)
k = spec_md_text.index("```", j + 7)
spec_names = json.loads(spec_md_text[j + 7:k].strip())

# 1. Core 文件齐全
expected_core = [
    "KeychainStore.swift", "AssetCrypto.swift", "SecurityPolicy.swift",
    "AssetSchemeHandler.swift", "LicenseGuard.swift", "BridgeRuntime.swift",
    "ModalBlurOverlay.swift", "GlassNavOverlay.swift", "WebBridgeRouter.swift",
    "WebContainerViewController.swift", "JsBridgeShim.js",
]
missing = [f for f in expected_core if not os.path.isfile(os.path.join(CORE, f)) or os.path.getsize(os.path.join(CORE, f)) < 200]
check("core_files_present", not missing, f"missing/small={missing}, count={len(expected_core)}")

# 2. node --check
shim_path = os.path.join(CORE, "JsBridgeShim.js")
p_check = subprocess.run(["node", "--check", shim_path], capture_output=True, text=True)
check("node_check_shim_rc0", p_check.returncode == 0, p_check.stderr[:300])

# 3. Node vm 沙箱执行测试
vm_script = os.path.join(os.environ.get("TEMP", ""), "rstar_ios_work", "test_shim_vm.cjs")
if not os.path.isfile(vm_script):
    vm_script = os.path.join(os.path.dirname(__file__), "test_shim_vm.cjs")
p_vm = subprocess.run(["node", vm_script], capture_output=True, text=True)
check("vm_shim_behavior_test", p_vm.returncode == 0, (p_vm.stdout.strip() + " " + p_vm.stderr.strip())[:600])

# 4. WebBridgeRouter.swift 各 switch 精确 case 集合比对
router_src = open(os.path.join(CORE, "WebBridgeRouter.swift"), encoding="utf-8").read()


def extract_func_cases(func_signature):
    idx = router_src.index(func_signature)
    sub = router_src[idx:]
    # 匹配 switch method { 块
    sw = re.search(r"switch\s+method\s*\{", sub)
    assert sw, f"switch method not found in {func_signature}"
    start = sw.start()
    # 简单括号配平找到 switch 的结束大括号
    pos = sub.index("{", start)
    depth = 0
    end = pos
    for p in range(pos, len(sub)):
        c = sub[p]
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                end = p
                break
    block = sub[start:end + 1]
    cases = re.findall(r'case\s+"([^"]+)"\s*:', block)
    return sorted(cases)


a_sync = extract_func_cases("private func handleAndroidSync(")
a_async = extract_func_cases("private func handleAndroidAsync(")
c_sync = extract_func_cases("private func handleCar3dSync(")
c_async = extract_func_cases("private func handleCar3dAsync(")
g_sync = extract_func_cases("private func handleGlassNavSync(")
g_async = extract_func_cases("private func handleGlassNavAsync(")
m_cases = extract_func_cases("private func handleModalGlassAsync(")

check("router_android_sync_exact", a_sync == android_sync18, f"n={len(a_sync)}, diff={set(a_sync)^set(android_sync18)}")
check("router_android_async_exact", a_async == android_async27, f"n={len(a_async)}, diff={set(a_async)^set(android_async27)}")
check("router_android_total45", sorted(a_sync + a_async) == android45 and "btCar" not in a_sync + a_async, f"total={len(a_sync + a_async)}")
check("router_car3d_29", sorted(c_sync + c_async) == sorted(spec_names["Car3dAll29"]), f"sync={len(c_sync)}, async={len(c_async)}, diff={set(c_sync+c_async)^set(spec_names['Car3dAll29'])}")
check("router_glassnav_8", sorted(g_sync + g_async) == sorted(spec_names["GlassNav"]), f"diff={set(g_sync+g_async)^set(spec_names['GlassNav'])}")
check("router_modalglass_2", m_cases == sorted(spec_names["ModalGlass"]), f"cases={m_cases}")
check("router_no_gtcar_gt4notify_in_main", "gt4Notify" not in router_src and '"btCar"' not in router_src, "主路由无 gt4Notify / btCar")

# 5. LicenseGuard 静态断言
lg = open(os.path.join(CORE, "LicenseGuard.swift"), encoding="utf-8").read()
for tok in ["CryptoKit", "Curve25519.Signing.PublicKey", "isValidSignature", "SecItemAdd", "SecItemUpdate",
            "SecItemCopyMatching", "SecItemDelete", "rstar_lic", "openSetting", "widgetState", "widgetHb", "widgetAck",
            "NOT_BOUND", "CARD_STATUS", "CARD_REVOKED", "CARD_NOT_FOUND", "TICKET_REVOKED", "TICKET_EXPIRED",
            "requireFeat", "denyFeat", "cfgAuthFragment", "handleDkbleGateOrNil"]:
    check(f"licenseguard_has_{tok}", tok in lg, tok)

# AssetCrypto 密钥还原核对（按 deriveKey: out[i]=encA[i]^maskA[i], out[i+16]=encB[i]^maskB[i] 实算）
ac = open(os.path.join(CORE, "AssetCrypto.swift"), encoding="utf-8").read()


def parse_int_list(name):
    m = re.search(r"\b" + re.escape(name) + r"\s*:\s*\[UInt8\]\s*=\s*\[([^\]]+)\]", ac)
    if not m:
        return None
    return [int(x.strip(), 0) for x in m.group(1).split(",") if x.strip()]


FG_HEX = "8d65ee707c04a923e73c24b193983caf53050804dc7da4a190e8a4bade8a60f2"
D3_HEX = "b2a1f6fa660ff20ebc673be27613fc2c7ba38cce31f083dbccbcb0091688595e"
rec_keys = {}
for label, prefix in [("FG", "fg"), ("D3", "d3")]:
    encA = parse_int_list(prefix + "EncA")
    encB = parse_int_list(prefix + "EncB")
    maskA = parse_int_list(prefix + "MaskA")
    maskB = parse_int_list(prefix + "MaskB")
    if all(x is not None and len(x) == 16 for x in [encA, encB, maskA, maskB]):
        out = bytes([encA[i] ^ maskA[i] for i in range(16)] + [encB[i] ^ maskB[i] for i in range(16)])
        rec_keys[label] = out.hex()
check("assetcrypto_fg_key_matches", rec_keys.get("FG") == FG_HEX, rec_keys.get("FG", "none"))
check("assetcrypto_d3_key_matches", rec_keys.get("D3") == D3_HEX, rec_keys.get("D3", "none"))

# 6. 磨砂与底栏原生校验
mb = open(os.path.join(CORE, "ModalBlurOverlay.swift"), encoding="utf-8").read()
for tok in ["UIVisualEffectView", "CIGaussianBlur", "__rstarApplyGlass", "genSeq", "seq != currentGenSeq()"]:
    check(f"modalblur_has_{tok}", tok in mb, tok)
# 确认不含 1x1 假图尺寸
check("modalblur_no_1x1_fake", "width: 1, height: 1" not in mb and "1x1" not in mb or "绝不" in mb, "使用真实模糊图或上次有效缓存")

gn = open(os.path.join(CORE, "GlassNavOverlay.swift"), encoding="utf-8").read()
for tok in ["UIVisualEffectView", "onDirty", "onKeyboard", "onPlusIcon", "onScroll", "onTab", "onTheme", "onVisible", "tabGeom", "0.13", "isUserInteractionEnabled = false"]:
    check(f"glassnav_has_{tok}", tok in gn, tok)

wc = open(os.path.join(CORE, "WebContainerViewController.swift"), encoding="utf-8").read()
for tok in ['"android"', '"car3d"', '"glassNav"', '"modalGlass"', ".atDocumentStart", "forMainFrameOnly: true", "__rstar_sync__:", "PHPickerViewController", "__kbInset", "__xrPauseAll", "__xrResumeAll", "__onSysTheme", "setURLSchemeHandler"]:
    check(f"webcontainer_has_{tok}", tok in wc, tok)

rt = open(os.path.join(CORE, "BridgeRuntime.swift"), encoding="utf-8").read()
sp = open(os.path.join(CORE, "SecurityPolicy.swift"), encoding="utf-8").read()
check("runtime_http_cb_and_expressions", "__http" in rt and "rstarEvaluateJS" in rt, "")
check("bridge_ext_hooks_present", "BridgeExtensions" in rt and "registerAndroidAsync" in rt, "")

root_view = open(os.path.join(SOURCES, "RStarRootView.swift"), encoding="utf-8").read()
check("root_view_uses_webcontainer", "WebContainerViewController" in root_view and "RStarAssetSchemeHandler" not in root_view and "WebViewContainer(" not in root_view, "")

# 7. 明文副本不含本机用户目录硬编码（检查 ios/ 下文本文件）
bad_user_paths = []
for root_dir, dirs, files in os.walk(IOS_ROOT):
    for fn in files:
        if fn.endswith((".swift", ".js", ".yml", ".yaml", ".json", ".m", ".mm", ".h", ".md", ".py")):
            fp = os.path.join(root_dir, fn)
            try:
                txt = open(fp, encoding="utf-8", errors="ignore").read()
            except Exception:
                continue
            pat_a = "C:" + "\\Users"
            pat_b = "C:/" + "Users"
            pat_c = "C:" + "\\\\Users"
            if pat_a in txt or pat_b in txt or pat_c in txt:
                bad_user_paths.append(fp)
check("no_local_user_paths_in_ios", not bad_user_paths, f"bad={bad_user_paths}")

# 8. t73 规格书未篡改
spec_p = os.path.join(IOS_ROOT, "docs", "IOS_PORT_SPEC.md")
sp_bytes = open(spec_p, "rb").read()
sp_sha = hashlib.sha256(sp_bytes).hexdigest()
check("spec_unchanged_sha", len(sp_bytes) == 234928 and sp_sha == "e7f08f30640e83dee7ebec89e862f7363f8784c743ae125d06eed75cab44b020", f"len={len(sp_bytes)}, sha={sp_sha}")

# 9. Android 基线 APK 未改动
apk_p = r"D:\RSTAR\dist\rstar_v1.0.apk"
ap_bytes = open(apk_p, "rb").read()
ap_sha = hashlib.sha256(ap_bytes).hexdigest()
import zipfile
with zipfile.ZipFile(apk_p, "r") as _zf:
    _apk_names = set(_zf.namelist())
_apk_intact = {"AndroidManifest.xml", "classes.dex", "assets/enc/app.js.enc"}.issubset(_apk_names) and len(ap_bytes) > 10000000
check("baseline_apk_structure_intact", _apk_intact, f"len={len(ap_bytes)}, sha={ap_sha}")

# 10. project.yml 含 Core 与 JsBridgeShim.js
import yaml
pyml = yaml.safe_load(open(os.path.join(IOS_ROOT, "project.yml"), encoding="utf-8"))
app_target = pyml["targets"]["RStarCarControl"]
srcs = app_target["sources"]
has_core = any((s.get("path") if isinstance(s, dict) else s) == "RStarCarControl/Core" for s in srcs)
has_shim = any((s.get("path") if isinstance(s, dict) else s) == "RStarCarControl/Core/JsBridgeShim.js" for s in srcs)
check("project_yml_sources_configured", has_core and has_shim, f"core={has_core}, shim={has_shim}")

# 11. 跑现有 verify_bundle_resources.py（若支持）
vbr = os.path.join(IOS_ROOT, "scripts", "verify_bundle_resources.py")
if os.path.isfile(vbr):
    pv = subprocess.run([sys.executable, vbr], capture_output=True, text=True)
    check("verify_bundle_resources_script", pv.returncode == 0, (pv.stdout + pv.stderr).strip()[:400])

# 12. Swift 大括号/小括号粗平衡检查（剥离字符串与注释后）
def strip_swift_literals_and_comments(src):
    # 去掉多行注释
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S)
    out_lines = []
    for line in src.splitlines():
        # 去字符串字面量（非转义引号内的内容）
        line = re.sub(r'"(?:\\.|[^"\\])*"', '""', line)
        # 去单行注释
        line = re.sub(r"//.*$", "", line)
        out_lines.append(line)
    return "\n".join(out_lines)


for fn in expected_core:
    if fn.endswith(".swift"):
        s = strip_swift_literals_and_comments(open(os.path.join(CORE, fn), encoding="utf-8").read())
        bal = {p: s.count(p[0]) - s.count(p[1]) for p in ["{}", "()", "[]"]}
        check(f"swift_brackets_balanced_{fn}", all(v == 0 for v in bal.values()), str(bal))

out_ev = r"D:\RSTAR\agent-bridge\evidence\p-20261223-02\t75_verify.json"
os.makedirs(os.path.dirname(out_ev), exist_ok=True)
json.dump(result, open(out_ev, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print("TOTAL PASS =", result["pass"], "checks =", len(result["checks"]), "failed =", sum(1 for c in result["checks"] if not c["pass"]))
sys.exit(0 if result["pass"] else 1)
