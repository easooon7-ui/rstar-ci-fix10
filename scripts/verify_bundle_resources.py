# -*- coding: utf-8 -*-
"""
校验 iOS 工程仓库内打包资源是否自包含完整（CI 与 t81 预检使用，不读取仓库外任何路径）。
"""
from __future__ import annotations

import json
import plistlib
import sys
from pathlib import Path

IOS_DIR = Path(__file__).resolve().parents[1]


def main() -> int:
    errors: list[str] = []
    res = IOS_DIR / "RStarCarControl" / "Resources"

    # 明文 index.html（both/plain 模式必须存在且非 114B 假壳）或 enc/index.html.enc（enc 模式）
    idx_plain = res / "index.html"
    idx_enc = res / "enc" / "index.html.enc"
    if idx_plain.is_file():
        if idx_plain.stat().st_size < 100_000:
            errors.append(f"index.html too small (suspect stub): {idx_plain.stat().st_size} bytes")
        else:
            txt = idx_plain.read_text(encoding="utf-8", errors="ignore").lower()
            if "<html" not in txt or "app.js" not in txt:
                errors.append("index.html does not reference expected html/app.js content")
    elif not idx_enc.is_file():
        errors.append("Neither index.html nor enc/index.html.enc exists in Resources")

    # 车模 GLB 或 3D 密文存在
    if not (res / "car_native.glb").is_file() and not (res / "enc3d" / "car_native.glb.enc").is_file():
        errors.append("car_native.glb (or enc3d/car_native.glb.enc) missing")

    for rel in ["app.js", "ui.css"]:
        p = res / rel
        pe = res / "enc" / f"{rel}.enc"
        if not p.is_file() and not pe.is_file():
            errors.append(f"{rel} missing")

    # AppIcon.appiconset 齐全
    appicon_dir = IOS_DIR / "RStarCarControl" / "Assets.xcassets" / "AppIcon.appiconset"
    contents_json = appicon_dir / "Contents.json"
    if not contents_json.is_file():
        errors.append("AppIcon.appiconset/Contents.json missing")
    else:
        c = json.loads(contents_json.read_text(encoding="utf-8"))
        imgs = c.get("images", [])
        if len(imgs) < 18:
            errors.append(f"AppIcon images count too small: {len(imgs)}")
        if not any(x.get("idiom") == "ios-marketing" and x.get("size") == "1024x1024" for x in imgs):
            errors.append("AppIcon 1024x1024 marketing entry missing")
        for item in imgs:
            fn = item.get("filename")
            if fn and not (appicon_dir / fn).is_file():
                errors.append(f"AppIcon file missing: {fn}")

    # Info.plist / Entitlements 可解析
    for rel in [
        "RStarCarControl/Info.plist",
        "RStarCarControl/RStarCarControl.entitlements",
        "RStarWidgetsExtension/Info.plist",
        "RStarWidgetsExtension/RStarWidgetsExtension.entitlements",
    ]:
        p = IOS_DIR / rel
        try:
            with open(p, "rb") as f:
                plistlib.load(f)
        except Exception as e:
            errors.append(f"{rel} invalid plist: {e}")

    # widget 图片进扩展
    w_res = IOS_DIR / "RStarWidgetsExtension" / "Resources"
    if len(list(w_res.glob("widget_*.png"))) < 15:
        errors.append("Widget extension Resources widget_*.png count < 15")

    if errors:
        print("[verify_bundle_resources] FAILED:")
        for e in errors:
            print("  -", e)
        return 1

    print("[verify_bundle_resources] OK: all iOS bundle resources self-contained and valid")
    return 0


if __name__ == "__main__":
    sys.exit(main())
