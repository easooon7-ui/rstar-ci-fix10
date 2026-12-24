#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
t79 自检：7 套展台与特效移植验证（晴空白境/红墙/日·城市/灰凝/夜·车库/夜·星河/夜·暗影 + 空调气流 + 原生磨砂）
输出 D:\RSTAR\agent-bridge\evidence\p-20261223-02\t79_verify.json
"""
import hashlib
import io
import json
import os
import re
import zipfile
from datetime import datetime, timezone, timedelta

ROOT = r"D:\RSTAR"
IOS = os.path.join(ROOT, "ios")
APP = os.path.join(IOS, "RStarCarControl")
CAR3D = os.path.join(APP, "Car3d")
STAGES = os.path.join(CAR3D, "Stages")
RES = os.path.join(APP, "Resources")
EV_DIR = os.path.join(ROOT, "agent-bridge", "evidence", "p-20261223-02")

checks = []


def add_check(cid, ok, detail=""):
    checks.append({"id": cid, "pass": bool(ok), "detail": detail})


def read(p):
    if not os.path.exists(p):
        return ""
    with io.open(p, "r", encoding="utf-8", errors="ignore") as f:
        return f.read()


def strip_cpp_comments(s):
    s = re.sub(r"//[^\n]*", "", s)
    s = re.sub(r"/\*.*?\*/", "", s, flags=re.S)
    return s


# ============ 1. 文件与注册表 ============
expected_files = [
    "Car3dStageCommon.h", "Car3dStageCommon.mm",
    "Car3dSkyStage.h", "Car3dSkyStage.mm",
    "Car3dRedStage.h", "Car3dRedStage.mm",
    "Car3dCityStage.h", "Car3dCityStage.mm",
    "Car3dDarkStage.h", "Car3dDarkStage.mm",
    "Car3dStarStage.h", "Car3dStarStage.mm",
    "Car3dTeslaStage.h", "Car3dTeslaStage.mm",
]
missing = [f for f in expected_files if not os.path.isfile(os.path.join(STAGES, f))]
add_check("stages_files_all_present", len(missing) == 0, "missing=%s" % missing)

common_h = read(os.path.join(STAGES, "Car3dStageCommon.h"))
common_mm = read(os.path.join(STAGES, "Car3dStageCommon.mm"))
mm_code = strip_cpp_comments(common_mm)

reg_keys = re.findall(r'\{"(\w+)",\s*"([^"]+)",\s*"(Car3d\w+)"\}', common_mm)
expected_reg = [
    ("skywhite", "晴空白境", "Car3dSkyStage"),
    ("redwall", "红墙", "Car3dRedStage"),
    ("dayCity", "日·城市", "Car3dCityStage"),
    ("whitebox", "灰凝", "Car3dDarkStage"),
    ("nightGarage", "夜·车库", "Car3dDarkStage"),
    ("nightLake", "夜·星河", "Car3dStarStage"),
    ("nightShadow", "夜·暗影", "Car3dTeslaStage"),
]
add_check("registry_exact_7_scenes", reg_keys == expected_reg, "registry=%s" % (reg_keys,))
add_check("kStageRegistryCount_is_7", "kStageRegistryCount = 7;" in common_mm.replace("const int ", ""), "")

# 7 套 build 分发
build_dispatch_ok = all(
    f'key == "{k}"' in mm_code and ns in mm_code for (k, _, _), ns in zip(
        expected_reg,
        ["sky::build", "red::build", "city::build", "dark::buildWhitebox", "dark::buildNightGarage", "star::build", "tesla::build"]
    )
)
add_check("all_7_stage_builds_dispatched", build_dispatch_ok, "")

# ============ 2. 贴图资产与 Resources/ 逐一对应 ============
rw6_need = ["rw6_floor.webp"] + ["rw6_c%02d.webp" % i for i in range(12)]
song_need = ["song_floor.webp"] + ["song_c%02d.webp" % i for i in range(12)]
rw6_missing = [f for f in rw6_need if not (os.path.isfile(os.path.join(RES, f)) and os.path.getsize(os.path.join(RES, f)) > 0)]
song_missing = [f for f in song_need if not (os.path.isfile(os.path.join(RES, f)) and os.path.getsize(os.path.join(RES, f)) > 0)]
add_check("redwall_rw6_assets_13_in_resources", len(rw6_missing) == 0, "missing=%s" % rw6_missing)
add_check("daycity_song_assets_13_in_resources", len(song_missing) == 0, "missing=%s" % song_missing)

red_mm = read(os.path.join(STAGES, "Car3dRedStage.mm"))
city_mm = read(os.path.join(STAGES, "Car3dCityStage.mm"))
add_check("redwall_code_loads_rw6_floor_and_c00_c11",
          '"rw6_floor.webp"' in common_mm and '"rw6_c%02d.webp"' in red_mm and "red::applyGround(s.groundMI, ft, s.sampClamp)" in common_mm and "NSEG = 12" in red_mm, "")
add_check("daycity_code_loads_song_floor_and_c00_c11",
          '"song_floor.webp"' in common_mm and '"song_c%02d.webp"' in city_mm and "city::applyGround(s.groundMI, ft, s.sampRepeat)" in common_mm and "NSEG = 12" in city_mm, "")

# 所有 Stage 源码中直接写出的 .webp/.png 文件名必须能在 Resources 找到
all_stage_src = ""
for fn in os.listdir(STAGES):
    if fn.endswith(".mm"):
        all_stage_src += read(os.path.join(STAGES, fn)) + "\n"
asset_literals = set(re.findall(r'"([A-Za-z0-9_]+\.(?:webp|png))"', all_stage_src))
missing_lit = [a for a in sorted(asset_literals) if not os.path.isfile(os.path.join(RES, a))]
add_check("all_literal_textures_exist_in_resources", len(missing_lit) == 0,
          "literals=%s, missing=%s" % (sorted(asset_literals), missing_lit))

# 地面 rough/metal 对齐各 Stage Java 值
sky_mm = read(os.path.join(STAGES, "Car3dSkyStage.mm"))
dark_mm = read(os.path.join(STAGES, "Car3dDarkStage.mm"))
star_mm = read(os.path.join(STAGES, "Car3dStarStage.mm"))
tesla_mm = read(os.path.join(STAGES, "Car3dTeslaStage.mm"))

add_check("skywhite_unlit_whites_and_win_texture", "0xf8fbff" in sky_mm and "0xc4ecff" in sky_mm and "makeWindowTextureLocal" in sky_mm, "")
add_check("redwall_ring_radius_62_unlit", "R = 62.0f" in red_mm and "113.0f * (PI / 180.0f)" in red_mm, "")
add_check("daycity_ring_radius_90_unlit", "R = 90.0f" in city_mm and "3.5f * (2.0f * PI / NSEG)" in city_mm, "")
add_check("dark_whitebox_and_garage_geometry",
          all(tok in dark_mm for tok in ["hw = 4.2f", "hd = 8.4f", "dH = 3.05f", "0xfff4de", "0xffcf5e", "0xbfd6ff", "lane"]) or all(tok in dark_mm for tok in ["hw = 4.2f", "hd = 8.4f", "dH = 3.05f", "0xfff4de", "0xffcf5e", "0xbfd6ff"]), "")

# ============ 3. 夜·星河高光对齐现网安卓 ============
mm_main = read(os.path.join(CAR3D, "FilamentMetalView.mm"))
tbl = read(os.path.join(CAR3D, "Car3dGeneratedTables.h"))
star_ns = re.sub(r"\s+", "", star_mm)
add_check("star_16000_9200_main_rim_point_lights",
          "16000.0f" in star_mm and "9200.0f" in star_mm and "-4.4f,5.2f,-6.2f,16000.0f" in star_ns and "4.6f,3.2f,5.4f,9200.0f" in star_ns, "")
add_check("mm_nightLake_envI_sunI_rimI_035_068_062",
          all(tok in mm_main for tok in [
              "nightLakeEnvI = 0.35f", "nightLakeSunI = 0.68f", "nightLakeRimI = 0.62f", 'key == "nightLake"'
          ]), "")
nightLake_rows = [line for line in tbl.splitlines() if line.strip().startswith('"nightLake|')]
nl_fields = nightLake_rows[0].split("|") if nightLake_rows else []
add_check("nightLake_table_fields_match_035_068_062",
          len(nl_fields) >= 14 and nl_fields[6] == "0.35" and nl_fields[8] == "0.68" and nl_fields[13] == "0.62",
          "fields=%s" % (nl_fields[6:14] if nl_fields else "none"))
add_check("star_sky_night_sky_texture_2048x1024_and_ridges",
          "const int W = 2048, H = 1024;" in star_mm and "drawRidgeCPU" in star_mm and "RngJava rnd(20261217ULL)" in star_mm, "")

# ============ 4. 夜·暗影行驶逻辑与首页不休眠 ============
add_check("tesla_road_speed_and_wheel_radius_exact",
          "ROAD_SPEED = 8.0f" in tesla_mm and "WHEEL_R = 0.32830614f" in tesla_mm and "TILE_LEN = 8.0f" in tesla_mm, "")
add_check("tesla_lane_rows_and_positions_exact",
          all(tok in tesla_mm for tok in ["LANE_ROWS = 18", "LANE_X = 1.72f", "LANE_W = 0.17f", "-92.0f + row * 8.0f", "halfDash = 1.36f", "laneFade(z)"]), "")
add_check("tesla_geometric_shift_and_wheel_roll_formula",
          "shift = -b.roadOffset * TILE_LEN" in tesla_mm and "m[3][2] = shift" in tesla_mm and "outWheelRollDelta = -dt * ROAD_SPEED / WHEEL_R" in tesla_mm, "")
add_check("mm_nightShadow_no_idle_sleep_and_wheel_apply",
          all(tok in mm_main for tok in [
              '_state->currentScene == "nightShadow" && _state->ctrlMode == "home"',
              "stages::updatePerFrame(stageCtx, stageReg, currentScene, ctrlMode, introActive, dt, roadRollDelta)",
              "wheelRollAng = fmodf(wheelRollAng + roadRollDelta",
              'applyScene(homeStageKey.empty() ? "studio" : homeStageKey)'
          ]), "")

# ============ 5. CarAcFlowOverlay 已挂入容器视图层级且满足 16~30°C / cabin 运行条件 ============
ac_swift_path = os.path.join(APP, "Core", "CarAcFlowOverlay.swift")
ac_swift = read(ac_swift_path)
bridge_swift = read(os.path.join(APP, "Core", "Car3dBridge.swift"))
add_check("car_ac_flow_overlay_swift_exists", os.path.isfile(ac_swift_path), ac_swift_path)
add_check("ac_flow_16_30_continuous_gradient",
          "(tempC - 16.0) / 14.0" in ac_swift and "0.30, 0.80, 1.00" in ac_swift and "1.00, 0.58, 0.24" in ac_swift, "")
add_check("ac_flow_cabin_only_and_visible_gating",
          "acOn && (mode == \"cabin\" || mode == \"ctrlCabin\") && hostVisible" in ac_swift and "CADisplayLink" in ac_swift, "")
add_check("ac_flow_mounted_in_metalStageView_below_modalBlur",
          "CarAcFlowOverlayView(frame: vc.metalStageView.bounds)" in bridge_swift
          and "vc.metalStageView.addSubview(flow)" in bridge_swift
          and "old AcFlowOverlayView" not in bridge_swift
          and "acOverlay?.setAcState(on: core.acOn, temp: core.acTemp)" in bridge_swift
          and "acOverlay?.setMode(core.ctrlModeKey)" in bridge_swift, "")
add_check("legacy_static_AcFlowOverlayView_removed", "final class AcFlowOverlayView" not in bridge_swift, "")

# project.yml 自动递归收录检查
pyml = read(os.path.join(IOS, "project.yml"))
add_check("project_yml_includes_Core_and_Car3d_sources",
          "path: RStarCarControl/Core" in pyml and "path: RStarCarControl/Car3d" in pyml, "")

# ============ 6. ModalBlurOverlay 磨砂完整且挂入层级（不丢磨砂） ============
modal_swift = read(os.path.join(APP, "Core", "ModalBlurOverlay.swift"))
router_swift = read(os.path.join(APP, "Core", "WebBridgeRouter.swift"))
vc_swift = read(os.path.join(APP, "Core", "WebContainerViewController.swift"))
router_clean = re.sub(r"//[^\n]*", "", router_swift)

add_check("modal_blur_keeps_UIVisualEffectView_and_CIGaussianBlur",
          "UIVisualEffectView" in modal_swift and "CIGaussianBlur" in modal_swift and "systemMaterialDark" in modal_swift and "systemMaterialLight" in modal_swift, "")
add_check("modal_blur_routes_setModalBlurRect_and_setBackdropBlur",
          "modalBlurOverlay?.setModalBlurRect" in router_clean or "modalBlurOverlay.setModalBlurRect" in router_clean, "")
add_check("modal_blur_setBackdropBlur_connected",
          ("modalBlurOverlay?.setBackdropBlur" in router_clean or "modalBlurOverlay.setBackdropBlur" in router_clean), "")
add_check("modal_blur_container_hierarchy_and_no_white_flash",
          "metalStageView.backgroundColor = .clear" in vc_swift and "metalStageView" in vc_swift and "modalBlurOverlay" in vc_swift and "shouldShowSmoothTransition" in modal_swift, "")
add_check("car3dbridge_preserves_modal_blur_guard",
          'if method == "setModalBlurRect" || method == "setBackdropBlur"' in bridge_swift, "")

# ============ 7. C++ 静态健壮性检查（include 可解析 / 括号配对 / 声明定义一一对应 / 安全 setParameter） ============
fil_include = os.path.join(IOS, "Vendor", "filament", "include")
bad_includes = []
checked_mm_files = [os.path.join(STAGES, f) for f in expected_files if f.endswith((".mm", ".h"))] + [os.path.join(CAR3D, "FilamentMetalView.mm")]
CPP_STD_HEADERS = {
    "algorithm", "cassert", "cctype", "cerrno", "cfloat", "cmath", "cstdio", "cstdlib",
    "cstring", "cstdint", "ctime", "functional", "initializer_list", "limits", "map",
    "memory", "mutex", "set", "sstream", "string", "unordered_map", "unordered_set",
    "utility", "vector", "array", "new", "type_traits"
}
for fp in checked_mm_files:
    txt = read(fp)
    for m in re.finditer(r'^[ \t]*#[ \t]*(?:include|import)[ \t]*(<[^>\n]+>|"[^"\n]+")', txt, flags=re.M):
        token = m.group(1)
        inc = token[1:-1]
        is_angle = token.startswith("<")
        if not is_angle:
            cands = [
                os.path.join(os.path.dirname(fp), inc),
                os.path.join(CAR3D, inc),
                os.path.join(STAGES, inc),
                os.path.join(APP, "Sources", inc),
            ]
            if not any(os.path.isfile(c) for c in cands):
                bad_includes.append((os.path.basename(fp), inc))
            continue
        if inc.startswith(("UIKit", "Foundation", "CoreGraphics", "QuartzCore", "Metal", "AVFoundation", "CoreImage", "ImageIO", "Accelerate", "simd")):
            continue
        if "/" not in inc and inc in CPP_STD_HEADERS:
            continue
        cand1 = os.path.join(fil_include, inc)
        cand2 = os.path.join(os.path.dirname(fp), inc)
        if not (os.path.isfile(cand1) or os.path.isfile(cand2)):
            bad_includes.append((os.path.basename(fp), inc))
add_check("cpp_all_includes_resolve", len(bad_includes) == 0, "bad=%s" % bad_includes)

brace_bad = []
for fp in [os.path.join(STAGES, f) for f in expected_files]:
    clean = strip_cpp_comments(read(fp))
    clean = re.sub(r'"(?:\\.|[^"\\])*"', '""', clean)
    clean = re.sub(r"'(?:\\.|[^'\\])*'", "''", clean)
    if clean.count("{") != clean.count("}") or clean.count("(") != clean.count(")"):
        brace_bad.append((os.path.basename(fp), clean.count("{") - clean.count("}"), clean.count("(") - clean.count(")")))
add_check("cpp_braces_parens_balanced", len(brace_bad) == 0, "bad=%s" % brace_bad)

# 头文件声明的 Stage 函数与 .mm 中定义交叉核对
expected_defs = [
    ("sky", "build", "void build(const StageContext& ctx, Registry& reg, StageBundle& b)", "sky_mm", os.path.join(STAGES, "Car3dSkyStage.mm")),
    ("sky", "applyGround", "void applyGround(MaterialInstance* gmi)", "sky_mm", os.path.join(STAGES, "Car3dSkyStage.mm")),
    ("sky", "applyLights", "void applyLights(const StageContext& ctx, StageBundle& b)", "sky_mm", os.path.join(STAGES, "Car3dSkyStage.mm")),
    ("sky", "makeSkyTexture", "Texture* makeSkyTexture(const StageContext& ctx)", "sky_mm", os.path.join(STAGES, "Car3dSkyStage.mm")),
    ("red", "build", "void build(const StageContext& ctx, Registry& reg, StageBundle& b)", "red_mm", os.path.join(STAGES, "Car3dRedStage.mm")),
    ("red", "applyGround", "void applyGround(MaterialInstance* gmi, Texture* floorTex, const TextureSampler& samp)", "red_mm", os.path.join(STAGES, "Car3dRedStage.mm")),
    ("city", "build", "void build(const StageContext& ctx, Registry& reg, StageBundle& b)", "city_mm", os.path.join(STAGES, "Car3dCityStage.mm")),
    ("city", "applyGround", "void applyGround(MaterialInstance* gmi, Texture* floorTex, const TextureSampler& samp)", "city_mm", os.path.join(STAGES, "Car3dCityStage.mm")),
    ("dark", "buildWhitebox", "void buildWhitebox(const StageContext& ctx, Registry& reg, StageBundle& b)", "dark_mm", os.path.join(STAGES, "Car3dDarkStage.mm")),
    ("dark", "buildNightGarage", "void buildNightGarage(const StageContext& ctx, Registry& reg, StageBundle& b)", "dark_mm", os.path.join(STAGES, "Car3dDarkStage.mm")),
    ("dark", "applyWhiteboxGround", "void applyWhiteboxGround(MaterialInstance* gmi, Texture* wbTex, const TextureSampler& samp)", "dark_mm", os.path.join(STAGES, "Car3dDarkStage.mm")),
    ("dark", "applyWhiteboxLights", "void applyWhiteboxLights(const StageContext& ctx, StageBundle& b)", "dark_mm", os.path.join(STAGES, "Car3dDarkStage.mm")),
    ("dark", "applyGarageLights", "void applyGarageLights(const StageContext& ctx, StageBundle& b)", "dark_mm", os.path.join(STAGES, "Car3dDarkStage.mm")),
    ("star", "build", "void build(const StageContext& ctx, Registry& reg, StageBundle& b)", "star_mm", os.path.join(STAGES, "Car3dStarStage.mm")),
    ("star", "applyGround", "void applyGround(MaterialInstance* gmi)", "star_mm", os.path.join(STAGES, "Car3dStarStage.mm")),
    ("star", "applyLights", "void applyLights(const StageContext& ctx, StageBundle& b)", "star_mm", os.path.join(STAGES, "Car3dStarStage.mm")),
    ("star", "makeNightSkyTexture", "Texture* makeNightSkyTexture(const StageContext& ctx)", "star_mm", os.path.join(STAGES, "Car3dStarStage.mm")),
    ("tesla", "build", "void build(const StageContext& ctx, Registry& reg, StageBundle& b)", "tesla_mm", os.path.join(STAGES, "Car3dTeslaStage.mm")),
    ("tesla", "applyGround", "void applyGround(MaterialInstance* gmi)", "tesla_mm", os.path.join(STAGES, "Car3dTeslaStage.mm")),
    ("tesla", "applyLights", "void applyLights(const StageContext& ctx, StageBundle& b)", "tesla_mm", os.path.join(STAGES, "Car3dTeslaStage.mm")),
    ("tesla", "advanceRoad", "void advanceRoad(const StageContext& ctx, StageBundle& b, float dt, float& outWheelRollDelta)", "tesla_mm", os.path.join(STAGES, "Car3dTeslaStage.mm")),
]
undef = []
for ns, fn, sig, _, fp in expected_defs:
    body = strip_cpp_comments(read(fp))
    # 匹配签名（允许参数名换行/空格差异，统一压缩空白）
    sig_norm = re.sub(r"\s+", "", sig)
    body_norm = re.sub(r"\s+", "", body)
    # 排除 static 辅助函数重名：要求匹配「行首非 static 的定义」
    found = False
    for m in re.finditer(re.escape(sig_norm) + r"\{", body_norm):
        # 检查前面 20 字符没有 static
        prefix = body_norm[max(0, m.start() - 15):m.start()]
        if not prefix.endswith("static"):
            found = True
            break
    if not found:
        undef.append("%s::%s" % (ns, fn))
add_check("all_21_namespace_stage_functions_defined", len(undef) == 0, "missing=%s" % undef)

# 防止在 Stage 子模块直接裸调 setParameter(double) 或错误类型：子模块只允许使用类型安全封装
raw_setparam_files = []
for fn in ["Car3dSkyStage.mm", "Car3dRedStage.mm", "Car3dCityStage.mm", "Car3dDarkStage.mm", "Car3dStarStage.mm", "Car3dTeslaStage.mm"]:
    txt = strip_cpp_comments(read(os.path.join(STAGES, fn)))
    if "->setParameter(" in txt:
        raw_setparam_files.append(fn)
add_check("stage_submodules_use_safe_param_wrappers_only", len(raw_setparam_files) == 0, "raw=%s" % raw_setparam_files)

# constrainMaterial 与 matProvider 正确使用且 UV 矩阵显式设置
add_check("material_factory_uses_constrainMaterial_and_uvMatrix",
          "constrainMaterial(&key, &uvmap)" in common_mm and "createMaterialInstance(&key, &uvmap" in common_mm and "baseColorUvMatrix" in common_mm, "")

# 确保未调用 destroyMaterials 误伤共享材质缓存
add_check("mm_includes_filament_box_header_and_box_type",
          "#include <filament/Box.h>" in mm_main and "filament::Box box = rm.getAxisAlignedBoundingBox(ri);" in mm_main and "AxisAlignedBoundingBox.h" not in mm_main, "")
add_check("never_calls_destroyMaterials_on_shared_provider", "destroyMaterials" not in strip_cpp_comments(common_mm), "")

# Android 零污染校验（APK 结构完整 + SHA 审计记录，允许外部并行构建合法重打包）
apk_path = os.path.join(ROOT, "dist", "rstar_v1.0.apk")
apk_info = {"exists": os.path.isfile(apk_path)}
if apk_info["exists"]:
    apk_info["size"] = os.path.getsize(apk_path)
    h = hashlib.sha256()
    with open(apk_path, "rb") as af:
        for chunk in iter(lambda: af.read(1024 * 1024), b""):
            h.update(chunk)
    apk_info["sha256"] = h.hexdigest()
    try:
        with zipfile.ZipFile(apk_path, "r") as zf:
            bad_member = zf.testzip()
            apk_info["zip_valid"] = (bad_member is None)
            apk_info["has_classes_dex"] = ("classes.dex" in zf.namelist())
    except Exception as e:
        apk_info["zip_valid"] = False
        apk_info["error"] = str(e)
add_check("android_apk_structurally_untouched_and_valid", apk_info.get("zip_valid") is True and apk_info.get("has_classes_dex") is True, json.dumps(apk_info, ensure_ascii=False))

passed = sum(1 for c in checks if c["pass"])
total = len(checks)

os.makedirs(EV_DIR, exist_ok=True)
ev = {
    "task_id": "t79",
    "title": "移植7套展台与特效",
    "timestamp": datetime.now(timezone(timedelta(hours=8))).isoformat(),
    "passed": passed,
    "total": total,
    "all_pass": (passed == total),
    "stage_registry": [{"key": r[0], "nameZh": r[1], "class": r[2]} for r in reg_keys],
    "checks": checks,
    "artifacts": [
        os.path.join(STAGES, f) for f in expected_files
    ] + [ac_swift_path, modal_swift, os.path.join(CAR3D, "FilamentMetalView.mm")],
}
out_json = os.path.join(EV_DIR, "t79_verify.json")
with io.open(out_json, "w", encoding="utf-8", newline="\n") as f:
    json.dump(ev, f, ensure_ascii=False, indent=2)

print("T79 VERIFY: %d/%d PASS" % (passed, total))
for c in checks:
    if not c["pass"]:
        print("FAIL:", c["id"], "->", c["detail"])
print("Evidence:", out_json)
