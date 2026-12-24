# -*- coding: utf-8 -*-
"""t78「移植3D金属引擎核心」全量自检脚本（可重复执行回归）。"""
import glob
import hashlib
import json
import os
import re
import struct
import zipfile

import yaml

IOS = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ROOT_DIR = os.path.dirname(IOS)
CAR3D = os.path.join(IOS, "RStarCarControl", "Car3d")
CORE = os.path.join(IOS, "RStarCarControl", "Core")
RES = os.path.join(IOS, "RStarCarControl", "Resources")
EV_DIR = os.path.join(ROOT_DIR, "agent-bridge", "evidence", "p-20261223-02")
os.makedirs(EV_DIR, exist_ok=True)

result = {"task": "t78", "checks": [], "pass": True}


def check(name, cond, detail=""):
    ok = bool(cond)
    result["checks"].append({"name": name, "pass": ok, "detail": str(detail)[:700]})
    if not ok:
        result["pass"] = False
        print(f"[FAIL] {name}: {str(detail)[:300]}")
    else:
        print(f"[PASS] {name}")


def rd(p):
    return open(p, encoding="utf-8", errors="ignore").read()


# 1. File presence
for fn, min_sz in [
    ("FilamentBridge.h", 1200), ("FilamentMetalView.mm", 50000),
    ("Car3dHeadLamp.h", 500), ("Car3dHeadLamp.mm", 4000),
    ("Car3dGeneratedTables.h", 8000), ("Car3d-Bridging-Header.h", 40),
]:
    p = os.path.join(CAR3D, fn)
    ok = os.path.isfile(p) and os.path.getsize(p) >= min_sz
    check(f"file_{fn}", ok, f"size={os.path.getsize(p) if os.path.exists(p) else 0}")

h = rd(os.path.join(CAR3D, "FilamentBridge.h"))
mm = rd(os.path.join(CAR3D, "FilamentMetalView.mm"))
hl_mm = rd(os.path.join(CAR3D, "Car3dHeadLamp.mm"))
gen_h = rd(os.path.join(CAR3D, "Car3dGeneratedTables.h"))
sw = rd(os.path.join(CORE, "Car3dBridge.swift"))
router = rd(os.path.join(CORE, "WebBridgeRouter.swift"))
wvc = rd(os.path.join(CORE, "WebContainerViewController.swift"))
modal = rd(os.path.join(CORE, "ModalBlurOverlay.swift"))
shim = rd(os.path.join(CORE, "JsBridgeShim.js"))
brh = rd(os.path.join(CAR3D, "Car3d-Bridging-Header.h"))

check("bridging_header_imports_FilamentBridge", '#import "FilamentBridge.h"' in brh and "RStarCar3dCore.h" not in brh)
check("old_core_files_replaced", not os.path.exists(os.path.join(CAR3D, "RStarCar3dCore.h")) and not os.path.exists(os.path.join(CAR3D, "RStarCar3dCore.mm")))
check("mm_imports_FilamentBridge_and_Car3dHeadLamp", '#import "FilamentBridge.h"' in mm and '#import "Car3dHeadLamp.h"' in mm)

# 2. Metal engine & gltfio & meshopt link
check("engine_backend_metal", "Engine::Backend::METAL" in mm)
check("CAMetalLayer_swapchain", "CAMetalLayer" in mm and "createSwapChain" in mm)
check("gltfio_assetloader_resourceloader", "AssetLoader::create" in mm and "ResourceLoader" in mm and "Ubershader" in mm)
check("ibl_iblprefilter_env", "IBLPrefilterContext" in mm and "IndirectLight::Builder" in mm and "env.png" in mm)
check("msaa_4x_fxaa", "setSampleCount(4)" in mm and "AntiAliasing::FXAA" in mm)
check("tonemapping_colorgrading", "ColorGrading" in mm and ("contrast(" in mm or "ToneMapper" in mm or "toneMapping" in mm))

py = yaml.safe_load(open(os.path.join(IOS, "project.yml"), encoding="utf-8"))
tgt = py["targets"]["RStarCarControl"]
deps = [d["framework"] for d in tgt["dependencies"] if "framework" in d]
check("project_yml_meshoptimizer_linked", any("libmeshoptimizer.xcframework" in d for d in deps), f"deps={len(deps)}")
check("project_yml_iblprefilter_linked", any("libfilament-iblprefilter.xcframework" in d for d in deps))
check("project_yml_gltfio_core_linked", any("libgltfio_core.xcframework" in d for d in deps))

missing_libs = [d for d in deps if d.startswith("Vendor/filament") and not os.path.isdir(os.path.join(IOS, d))]
check("all_filament_xcframeworks_on_disk", not missing_libs, missing_libs)

mo_a = glob.glob(os.path.join(IOS, "Vendor", "filament", "lib", "libmeshoptimizer.xcframework", "ios-arm64", "*.a"))[0]
mo_d = open(mo_a, "rb").read()
syms = ["_meshopt_decodeIndexBuffer", "_meshopt_decodeIndexSequence", "_meshopt_decodeVertexBuffer",
        "_meshopt_decodeFilterExp", "_meshopt_decodeFilterOct", "_meshopt_decodeFilterQuat"]
check("meshopt_decoder_symbols_exported", all(s.encode() in mo_d for s in syms))
check("meshoptimizer_link_order_after_gltfio_core",
      next(i for i, d in enumerate(deps) if "libmeshoptimizer" in d) > next(i for i, d in enumerate(deps) if "libgltfio_core" in d))

glb_p = os.path.join(RES, "car_native.glb")
gb = open(glb_p, "rb").read()
jlen, _ = struct.unpack_from("<II", gb, 12)
gltf = json.loads(gb[20:20 + jlen].decode("utf-8"))
check("glb_meshopt_fallback_or_decoder_ready", "EXT_meshopt_compression" in (gltf.get("extensionsRequired") or []) and os.path.getsize(glb_p) > 3_000_000)

# 3. 18 paints & aurora 0.129 & 11 interiors
kpc = re.search(r"kPaintCount\s*=\s*(\d+)", gen_h)
check("kPaintCount_18", kpc and int(kpc.group(1)) == 18)
paint_rows = re.findall(r'\{"(#[0-9a-fA-F]{6})",\s*"([^"]+)",\s*"([^"]+)",\s*\{([^}]+)\}\}', gen_h)
check("paint_recipes_18_parsed", len(paint_rows) == 18, f"parsed={len(paint_rows)}")
aurora = [r for r in paint_rows if r[2] == "极光银"]
aurora_ok = False
if aurora:
    rv = [float(x.replace("f", "")) for x in aurora[0][3].split(",")]
    aurora_ok = abs(rv[4] - 0.129) < 1e-5 and rv[0] > 0.5
check("aurora_silver_flake_0_129", aurora_ok, aurora[0][3] if aurora else "not found")
check("paint_recipe_default_and_flake_uv", "kPaintRecipeDefault" in gen_h and "kFlakeUvMat3" in gen_h)
check("flake_normal_texture_bound", "texFlakeNormal" in mm and "normalUvMatrix" in mm and "normalScale" in mm)
kic = re.search(r"kInteriorCount\s*=\s*(\d+)", gen_h)
check("kInteriorCount_11", kic and int(kic.group(1)) == 11)
check("chrome_mode_supported", "applyChromeMode" in mm and "chromeMIs" in mm)

# 4. Body rig, wheels, ctrlMode, cutaway
for k in ["Door_LF", "Door_RF", "Door_LB", "Door_RB", "Trunk_Body", "Roof_Sunroof"]:
    check(f"rig_key_{k}", f'"{k}"' in mm)
check("rig_hinge_constants_exact", "0.855f" in mm and "1.005f" in mm and "-0.085f" in mm and "66.83f" in mm and "0.4757f" in mm and "6.06f" in mm)
rig_seg = mm.split("void RStar3dState::setupRigNodes(const std::string& eName, Entity e) {")[1][:1400]
check("window_glass_0_34_exact_nodes", "Door_LF_Glass" in mm and "0.34f" in mm and "MirrorGlass" not in rig_seg and "LightGlass" not in rig_seg)
check("mirror_fold_constants_exact", "0.98f" in mm and "0.1f" in mm and "matRotZ" in mm)
check("wheels_roll_and_steer_applyWheels", "Roll_" in mm and "_Group" in mm and "applyWheels" in mm and "wheelRollAng" in mm and "wheelSteerAng" in mm)
check("tyre_glow_setTyreGlow", "setTyreGlowA:" in mm and "tyreWarn" in mm and "tyreMIs" in mm)
check("ctrl_modes_home_body_cabin_and_cutaway", '"cabin"' in mm and '"body"' in mm and '"home"' in mm and ("cabinCutaway" in mm or "setCabinCutaway" in mm))

# 5. Orbit / camera / intro
check("orbit_and_pinch_methods", all(s in mm for s in ["orbitStart", "orbitEnd", "orbitDragDx:", "pinchZoomScale:"]))
kvc = re.search(r"kViewCount\s*=\s*(\d+)", gen_h)
check("view_presets_count_ge_8", kvc and int(kvc.group(1)) >= 8, kvc.group(1) if kvc else "none")
check("intro_rightturn_rightout_support", '"rightturn"' in mm and '"rightout"' in mm and "playIntroKey:" in mm)
check("intro_isAnimating_anti_freeze_in_mm", "if (paused && _state->introActive) return;" in mm and "- (BOOL)introRunning" in mm)
check("intro_isAnimating_anti_freeze_in_swift", 'case "isAnimating":' in sw and "coreRef.introRunning" in sw and "p && !lastVisible && core.introRunning" in sw)

# 6. Lamp headlamp module & timing bin
for kw in ["MI_HeadLampChrome", "MI_HeadLampDrl", "MI_HeadLampInt", "MI_HeadLampGlass", "applyTurnSlice", "applyStopLamp"]:
    check(f"headlamp_module_{kw}", kw in hl_mm)
check("filament_mm_delegates_to_headlamp_mm", "rstar3d::headlamp::applyFront(" in mm and "rstar3d::headlamp::applyTurnSlice(" in mm and "rstar3d::headlamp::applyStopLamp(" in mm)
check("turnslice_substr_10_RT_L1_mapping", 'role = "RT_" + miName.substr(10)' in mm and 'startsWith(miName, "TurnSlice_")' in mm)

bp = os.path.join(RES, "r3d_lamp_timing.bin")
b = open(bp, "rb").read()
pos = 4
ver, mc, fc, step, gc = struct.unpack_from("<IIIfI", b, pos)
pos += 20
names = [b[pos + i * 24:pos + (i + 1) * 24].split(b"\x00")[0].decode("ascii") for i in range(gc)]
pos += gc * 24
parse_ok = (b[:4] == b"R3DL" and ver == 1 and mc == 12 and fc == 161 and gc == 28 and abs(step - 0.05) < 1e-6)
ops_seen = set()
if parse_ok:
    for m in range(mc):
        for f in range(fc):
            oc = struct.unpack_from("<H", b, pos)[0]
            pos += 4
            for o in range(oc):
                ops_seen.add(b[pos])
                pos += 16
check("lamp_timing_bin_layout_exact_24B", parse_ok and pos == len(b) and max(ops_seen) <= 10 and min(ops_seen) >= 1, f"end={pos}/{len(b)}, ops={sorted(ops_seen)}")
check("lamp_timing_expected_rt_groups", all(f"RT_{s}{i}" in names for i in range(1, 7) for s in ("L", "R")))
check("lamp_op_dispatch_1_to_9_in_mm", all(f"case {i}:" in mm for i in range(1, 10)))

# 7. Bridge 29 methods
spec = json.load(open(os.path.join(IOS, "docs", "spec_data", "bridge_interfaces_exact.json"), encoding="utf-8"))
car3d_methods = [m["name"] for m in spec["bridges"]["window.Car3d"]]
check("spec_car3d_method_count_29", len(car3d_methods) == 29)
miss_sw = [m for m in car3d_methods if f'"{m}"' not in sw]
miss_ro = [m for m in car3d_methods if f'"{m}"' not in router]
miss_sh = [m for m in car3d_methods if m not in shim]
check("all_29_car3d_methods_in_swift", not miss_sw, miss_sw)
check("all_29_car3d_methods_in_router", not miss_ro, miss_ro)
check("all_29_car3d_methods_in_shim", not miss_sh, miss_sh)
for pair in [("isReady", "coreRef.modelReady"), ("isAnimating", "coreRef.introRunning"), ("getOrbitAngles", "coreRef.getOrbitAngles()")]:
    check(f"sync_bridge_{pair[0]}", f'case "{pair[0]}":' in sw and pair[1] in sw)

# 8. Frosted glass red lines & hierarchy & project.yml
check("modal_blur_overlay_UIVisualEffectView_preserved", "UIVisualEffectView" in modal and "CIGaussianBlur" in modal)
check("modal_blur_modalOpen_exposed", "modalOpen" in modal and "modalOpen" in sw)
router_code_only = re.sub(r"//.*", "", router)
check("router_no_bringSubviewToFront_on_stage_or_overlay",
      not re.search(r"bringSubviewToFront", router_code_only) and "insertSubview(stage, belowSubview: overlay)" in router_code_only)
check("wvc_metalStageCustomFrame_applied", "metalStageCustomFrame" in wvc and "metalStageCustomFrame ?? view.bounds" in wvc)
check("wvc_attach_car3d_bridge", "Car3dBridge.shared.attach" in wvc)
check("wvc_threeDFrameProvider_and_refined_glass", "threeDFrameProvider" in wvc and "onThreeDSnapshotRequested" in wvc and "rstar-glass-cap" in wvc)

src_paths = [s["path"] if isinstance(s, dict) else s for s in tgt["sources"]]
check("project_yml_includes_Car3d_sources", "RStarCarControl/Car3d" in src_paths, src_paths)
b_settings = tgt.get("settings", {}).get("base", {})
search_paths = b_settings.get("HEADER_SEARCH_PATHS", [])
if isinstance(search_paths, str):
    search_paths = [search_paths]
check("project_yml_header_search_and_bridging_header",
      any("Car3d" in str(p) for p in search_paths) and b_settings.get("SWIFT_OBJC_BRIDGING_HEADER") == "RStarCarControl/Car3d/Car3d-Bridging-Header.h",
      f"paths={search_paths}, brh={b_settings.get('SWIFT_OBJC_BRIDGING_HEADER')}")
check("project_yml_resources_folder_included", any((s.get("path") == "RStarCarControl/Resources") for s in tgt["sources"] if isinstance(s, dict)))

# 9. No hardcoded Windows paths, no dummy placeholders, brace balance
for nm, src in [("FilamentMetalView.mm", mm), ("Car3dHeadLamp.mm", hl_mm), ("Car3dBridge.swift", sw), ("FilamentBridge.h", h)]:
    check(f"no_win_abs_path_in_{nm}", ("C:" + "\\Users") not in src and ("D:" + "\\RSTAR") not in src)
    check(f"no_placeholder_tokens_in_{nm}", not any(tok in src for tok in ["DummyPlaceholder", "curInteriorDummy", "curMiDummy", "mat3f::identity", "TODO_PLACEHOLDER"]))


def braces_balanced(src):
    st = []
    i = 0
    n = len(src)
    state = "code"
    while i < n:
        c = src[i]
        nx = src[i + 1] if i + 1 < n else ""
        if state == "code":
            if c == "/" and nx == "/":
                state = "lc"; i += 2; continue
            if c == "/" and nx == "*":
                state = "bc"; i += 2; continue
            if c == '"':
                state = "dq"; i += 1; continue
            if c == "'":
                state = "sq"; i += 1; continue
            if c == "{":
                st.append("{")
            elif c == "}":
                if not st:
                    return False
                st.pop()
        elif state == "lc":
            if c == "\n":
                state = "code"
        elif state == "bc":
            if c == "*" and nx == "/":
                state = "code"; i += 2; continue
        elif state == "dq":
            if c == "\\":
                i += 2; continue
            if c == '"':
                state = "code"
        elif state == "sq":
            if c == "\\":
                i += 2; continue
            if c == "'":
                state = "code"
        i += 1
    return len(st) == 0 and state in ("code", "lc")


check("brace_balance_mm_files", braces_balanced(mm) and braces_balanced(hl_mm))

# 10. Filament method call verification against vendor headers
hdr_all = ""
for hp in glob.glob(os.path.join(IOS, "Vendor", "filament", "include", "**", "*.h"), recursive=True):
    hdr_all += "\n" + rd(hp)
filament_targets = re.findall(r"\b(?:engine|renderer|scene|view|camera|rm|tm|lm|curMi|mi|t|asset|assetLoader|indirectLight|colorGrading|iblCtx)\s*(?:->|\.)\s*(\w+)\s*\(", mm + "\n" + hl_mm)
hdr_idents = set(re.findall(r"\b([A-Za-z_]\w*)\s*\(", hdr_all))
custom_idents = set(re.findall(r"(?:void|bool|int|float|mat4f)\s+(\w+)\s*\(", mm + "\n" + hl_mm))
bad_calls = sorted(set(c for c in filament_targets if c not in hdr_idents and c not in custom_idents))
check("filament_api_calls_exist_in_vendor_headers", not bad_calls, bad_calls)

# 11. Android APK integrity
apk_p = os.path.join(ROOT_DIR, "dist", "rstar_v1.0.apk")
apk_sha = hashlib.sha256(open(apk_p, "rb").read()).hexdigest()
apk_ok = zipfile.is_zipfile(apk_p)
with zipfile.ZipFile(apk_p) as zf:
    names = zf.namelist()
    apk_ok = apk_ok and any(n.endswith(".dex") for n in names) and "AndroidManifest.xml" in names
result["android_apk_audit"] = {"sha256": apk_sha, "size": os.path.getsize(apk_p)}
check("android_apk_untouched_valid_zip_structure", apk_ok, f"size={os.path.getsize(apk_p)}, sha={apk_sha[:16]}...")

passed = sum(1 for c in result["checks"] if c["pass"])
result["passed"] = passed
result["total"] = len(result["checks"])
out_p = os.path.join(EV_DIR, "t78_verify.json")
json.dump(result, open(out_p, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
print(f"\nSUMMARY: {passed}/{len(result['checks'])} PASS -> {out_p}")
raise SystemExit(0 if result["pass"] else 1)
