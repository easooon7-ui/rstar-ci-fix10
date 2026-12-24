# -*- coding: utf-8 -*-
"""
R星车控 iOS 资产同步脚本（t74）

只读读取 Android 现网真源：
  1. <repo>/apk_full/assets/                      68 个现网前端/3D/图片明文资产（build_all.py --protect 加密前唯一真源）
  2. <repo>/apk_full/res/drawable-nodpi/widget_*   21 个桌面小组件底图/遮罩/图标 PNG
  3. <repo>/res_src/ic_launcher_rstar_master.png   App 图标母图（生成 AppIcon.appiconset 全尺寸）

输出（全部自包含在 ios/ 目录内，CI 与无 Mac 打包无需访问 D 盘源目录）：
  - RStarCarControl/Resources/                     主 App 业务资源（通过 XcodeGen folder reference 保留子目录）
  - RStarWidgetsExtension/Resources/               小组件扩展 Resources 目录（widget_*.png 平铺）
  - RStarCarControl/Assets.xcassets/AppIcon.appiconset/  全尺寸 AppIcon + Contents.json

模式（--mode，默认 both）：
  both  : 明文 68 资产全量拷贝 + 额外生成 enc/*.enc(3) 与 enc3d/*.enc(30) 密文副本（运行时优先明文，零解密失败面）
  plain : 仅拷贝明文 68 资产
  enc   : 仅生成密文 enc/*.enc、enc3d/*.enc，非保护明文资产与 widget 图照常拷贝（index.html 也写一份真明文避免假壳）

加密格式与 scripts/sg_crypto.mjs、scripts/c3d_crypto.mjs、SecurityGuard.decryptAsset、AssetCrypt 完全一致：
  AES-256-GCM，12B 随机 IV，AAD 为空，输出布局 = IV(12) || Ciphertext || Tag(16)。
  FG hex = 8d65ee707c04a923e73c24b193983caf53050804dc7da4a190e8a4bade8a60f2
  D3 hex = b2a1f6fa660ff20ebc673be27613fc2c7ba38cce31f083dbccbcb0091688595e
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

IOS_DIR = Path(__file__).resolve().parents[1]
DEFAULT_REPO_ROOT = IOS_DIR.parent

# 与 scripts/c3d_assets.py 的 C3D_FILES 完全一致（30 项）
C3D_FILES = (
    ["car_native.glb", "env.png", "dawn_ridge.png", "dawn_sky.png"]
    + ["rw6_floor.webp"] + [f"rw6_c{i:02d}.webp" for i in range(12)]
    + ["song_floor.webp"] + [f"song_c{i:02d}.webp" for i in range(12)]
)

FG_KEY_HEX = "8d65ee707c04a923e73c24b193983caf53050804dc7da4a190e8a4bade8a60f2"
D3_KEY_HEX = "b2a1f6fa660ff20ebc673be27613fc2c7ba38cce31f083dbccbcb0091688595e"

FG_NAMES = ("index.html", "app.js", "home-dock2.js")

# iOS 全尺寸 AppIcon（idiom, size_pt_str, scale_int, filename）
ICON_SPECS = [
    ("iphone", "20x20", 2, "icon-20@2x.png"),
    ("iphone", "20x20", 3, "icon-20@3x.png"),
    ("iphone", "29x29", 2, "icon-29@2x.png"),
    ("iphone", "29x29", 3, "icon-29@3x.png"),
    ("iphone", "40x40", 2, "icon-40@2x.png"),
    ("iphone", "40x40", 3, "icon-40@3x.png"),
    ("iphone", "60x60", 2, "icon-60@2x.png"),
    ("iphone", "60x60", 3, "icon-60@3x.png"),
    ("ipad", "20x20", 1, "icon-ipad-20.png"),
    ("ipad", "20x20", 2, "icon-ipad-20@2x.png"),
    ("ipad", "29x29", 1, "icon-ipad-29.png"),
    ("ipad", "29x29", 2, "icon-ipad-29@2x.png"),
    ("ipad", "40x40", 1, "icon-ipad-40.png"),
    ("ipad", "40x40", 2, "icon-ipad-40@2x.png"),
    ("ipad", "76x76", 1, "icon-ipad-76.png"),
    ("ipad", "76x76", 2, "icon-ipad-76@2x.png"),
    ("ipad", "83.5x83.5", 2, "icon-ipad-83.5@2x.png"),
    ("ios-marketing", "1024x1024", 1, "icon-1024.png"),
]

CORE_WIDGET_NAMES = (
    "widget_car_base.png", "widget_car_mask.png", "widget_car_final.png",
    "widget_ic_lock.png", "widget_ic_start_v3.png", "widget_ic_ac.png",
    "widget_ic_trunk.png", "widget_ic_find.png", "widget_preview_2x2.png",
    "widget_preview_4x2.png",
)


def sha256_hex(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def strip_html_comments(s: str) -> str:
    return re.sub(r"<!--.*?-->", "", s, flags=re.S)


class AesGcmEncryptor:
    """优先使用 cryptography；缺失时回退系统 node:crypto（零第三方 Python 依赖可运行）。"""

    def __init__(self) -> None:
        self.aesgcm_cls = None
        self.node_ok = False
        try:
            from cryptography.hazmat.primitives.ciphers.aead import AESGCM  # type: ignore
            self.aesgcm_cls = AESGCM
        except Exception:
            self.node_ok = shutil.which("node") is not None

    def encrypt(self, plain: bytes, key: bytes) -> bytes:
        iv = os.urandom(12)
        blob = self._raw_encrypt(iv, plain, key)
        # 立即自解密回验，确保落盘密文 100% 可解
        dec = self._decrypt(blob, key)
        if dec != plain:
            raise RuntimeError("AES-GCM self-verify decrypt mismatch!")
        return blob

    def _raw_encrypt(self, iv: bytes, plain: bytes, key: bytes) -> bytes:
        if self.aesgcm_cls is not None:
            ct_and_tag = self.aesgcm_cls(key).encrypt(iv, plain, None)
            return iv + ct_and_tag
        return self._node_call("encrypt", iv, plain, key)

    def _decrypt(self, blob: bytes, key: bytes) -> bytes:
        if self.aesgcm_cls is not None:
            return self.aesgcm_cls(key).decrypt(blob[:12], blob[12:], None)
        return self._node_call("decrypt", blob[:12], blob[12:], key)

    @staticmethod
    def _node_call(mode: str, iv: bytes, data: bytes, key: bytes) -> bytes:
        script = (
            "const fs=require('fs'),c=require('crypto');"
            "const m=process.argv[1],k=Buffer.from(process.argv[2],'hex'),iv=Buffer.from(process.argv[3],'hex'),b=fs.readFileSync(0);"
            "if(m==='encrypt'){const e=c.createCipheriv('aes-256-gcm',k,iv);e.setAAD(Buffer.alloc(0));"
            "process.stdout.write(Buffer.concat([e.update(b),e.final(),e.getAuthTag()]));}"
            "else{const ct=b.subarray(0,b.length-16),tag=b.subarray(b.length-16);"
            "const d=c.createDecipheriv('aes-256-gcm',k,iv);d.setAuthTag(tag);"
            "process.stdout.write(Buffer.concat([d.update(ct),d.final()]));}"
        )
        p = subprocess.run(
            ["node", "-e", script, mode, key.hex(), iv.hex()],
            input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False,
        )
        if p.returncode != 0:
            raise RuntimeError("node AES-GCM fallback failed: " + p.stderr.decode("utf-8", "replace"))
        return p.stdout


def safe_clean_dir(d: Path, allowed_root: Path) -> None:
    resolved = d.resolve()
    root = allowed_root.resolve()
    if root not in resolved.parents and resolved != root:
        raise RuntimeError(f"Refuse to clean outside allowed root: {resolved}")
    if resolved.exists():
        shutil.rmtree(resolved)
    resolved.mkdir(parents=True, exist_ok=True)


def generate_app_icons(master_path: Path, xcassets_dir: Path) -> int:
    from PIL import Image  # type: ignore

    if not master_path.is_file():
        raise FileNotFoundError(f"Icon master not found: {master_path}")

    img = Image.open(master_path)
    img.load()
    has_alpha = img.mode in ("RGBA", "LA") or (img.mode == "P" and "transparency" in img.info)
    has_transparency = False
    if has_alpha:
        rgba = img.convert("RGBA")
        alpha = rgba.getchannel("A")
        lo, hi = alpha.getextrema()
        has_transparency = lo < 255
    else:
        rgba = img.convert("RGBA")

    appicon_dir = xcassets_dir / "AppIcon.appiconset"
    safe_clean_dir(appicon_dir, xcassets_dir)

    (xcassets_dir / "Contents.json").write_text(
        json.dumps({"info": {"version": 1, "author": "xcode"}}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    images_entries = []
    for idiom, size_str, scale, fname in ICON_SPECS:
        w_str, h_str = size_str.split("x")
        w = int(round(float(w_str) * scale))
        h = int(round(float(h_str) * scale))
        resized = rgba.resize((w, h), Image.Resampling.LANCZOS)
        # App Store 1024x1024 不允许透明通道；若母图带透明，统一合成到深蓝黑底确保合规
        if has_transparency or idiom == "ios-marketing":
            bg = Image.new("RGB", (w, h), (16, 20, 32))
            bg.paste(resized, mask=resized.getchannel("A"))
            out_img = bg
        else:
            out_img = resized.convert("RGB")
        out_img.save(appicon_dir / fname, format="PNG", optimize=True)
        images_entries.append({
            "size": size_str,
            "idiom": idiom,
            "filename": fname,
            "scale": f"{scale}x",
        })

    contents = {
        "images": images_entries,
        "info": {"version": 1, "author": "xcode"},
    }
    (appicon_dir / "Contents.json").write_text(
        json.dumps(contents, ensure_ascii=False, indent=2) + "\n", encoding="utf-8",
    )
    return len(images_entries)


def main() -> int:
    ap = argparse.ArgumentParser(description="Sync RStar assets into self-contained iOS Resources")
    ap.add_argument("--mode", choices=("both", "plain", "enc"), default="both",
                    help="both=明文+密文双轨(默认), plain=仅明文, enc=密文+非保护明文")
    ap.add_argument("--repo-root", default=str(DEFAULT_REPO_ROOT),
                    help="Android 工程根目录（默认由 ios/ 的上级目录自动推导）")
    ap.add_argument("--assets-dir", default=None, help="覆盖 assets 源目录")
    ap.add_argument("--skip-icons", action="store_true", help="跳过 AppIcon 生成（调试用）")
    args = ap.parse_args()

    repo_root = Path(args.repo_root).resolve()
    assets_src = Path(args.assets_dir).resolve() if args.assets_dir else (repo_root / "apk_full" / "assets")
    drawable_dir = repo_root / "apk_full" / "res" / "drawable-nodpi"
    icon_master = repo_root / "res_src" / "ic_launcher_rstar_master.png"

    if not assets_src.is_dir():
        print(f"[ERROR] 明文资产源目录不存在: {assets_src}", file=sys.stderr)
        return 2
    if not drawable_dir.is_dir():
        print(f"[ERROR] drawable-nodpi 目录不存在: {drawable_dir}", file=sys.stderr)
        return 2

    # 1. 收集明文源资产（只读），并做「真页面非假壳」硬校验
    plain_map: dict[str, Path] = {}
    for p in sorted(assets_src.rglob("*")):
        if p.is_file() and ".enc" not in p.suffixes and not p.name.endswith(".enc"):
            rel = p.relative_to(assets_src).as_posix()
            plain_map[rel] = p

    required_plain = list(C3D_FILES) + list(FG_NAMES) + [
        "ui.css", "home-dock2.css", "scene_thumb_daycity.jpg", "scene_thumb_whitebox.jpg",
        "hc_car.png", "car_home.jpg", "pre_title_w.png",
    ]
    missing = [r for r in required_plain if r not in plain_map]
    if missing:
        print(f"[ERROR] 缺少必需明文资产: {missing}", file=sys.stderr)
        return 3

    # 防假壳校验：index.html / app.js / car_native.glb 必须是真实现网内容
    idx_bytes = plain_map["index.html"].stat().st_size
    app_bytes = plain_map["app.js"].stat().st_size
    glb_bytes = plain_map["car_native.glb"].stat().st_size
    if idx_bytes < 100_000 or app_bytes < 100_000 or glb_bytes < 1_000_000:
        print(f"[ERROR] 源资产疑似假壳/残缺 index.html={idx_bytes} app.js={app_bytes} glb={glb_bytes}", file=sys.stderr)
        return 4

    # 2. widget 资产检查
    widget_files = sorted(drawable_dir.glob("widget_*"))
    widget_pngs = [p for p in widget_files if p.is_file() and p.suffix.lower() == ".png"]
    if len(widget_pngs) < 15 or not all((drawable_dir / n).is_file() for n in CORE_WIDGET_NAMES):
        print(f"[ERROR] widget_* 资源不完整（仅 {len(widget_pngs)} 个 PNG）", file=sys.stderr)
        return 5

    # 3. 输出目录
    res_dir = IOS_DIR / "RStarCarControl" / "Resources"
    w_res_dir = IOS_DIR / "RStarWidgetsExtension" / "Resources"
    xcassets_dir = IOS_DIR / "RStarCarControl" / "Assets.xcassets"
    safe_clean_dir(res_dir, IOS_DIR)
    safe_clean_dir(w_res_dir, IOS_DIR)

    manifest_plain: dict[str, dict] = {}
    manifest_enc: dict[str, dict] = {}

    # 4. 明文资产同步
    plain_written = 0
    if args.mode in ("both", "plain", "enc"):
        # plain/both 全量明文；enc 模式也保留全部非保护明文，且 index.html 写明文以便人工调试兜底
        for rel, src in sorted(plain_map.items()):
            is_fg = rel in FG_NAMES
            is_c3d = rel in C3D_FILES
            if args.mode in ("both", "plain") or (not is_fg and not is_c3d):
                dst = res_dir / rel
                dst.parent.mkdir(parents=True, exist_ok=True)
                data = src.read_bytes()
                dst.write_bytes(data)
                manifest_plain[rel] = {"bytes": len(data), "sha256": sha256_hex(data)}
                plain_written += 1

    # 5. 密文资产生成（FG 3 个 + D3 30 个）
    enc_written = 0
    if args.mode in ("both", "enc"):
        enc_dir = res_dir / "enc"
        enc3d_dir = res_dir / "enc3d"
        enc_dir.mkdir(parents=True, exist_ok=True)
        enc3d_dir.mkdir(parents=True, exist_ok=True)
        enc = AesGcmEncryptor()
        fg_key = bytes.fromhex(FG_KEY_HEX)
        d3_key = bytes.fromhex(D3_KEY_HEX)

        # index.html 与 Android obfuscate_assets.py 一致去 HTML 注释且保留 !important 数量
        raw_idx = plain_map["index.html"].read_bytes()
        txt = raw_idx.decode("utf-8")
        imp_before = txt.count("!important")
        clean_txt = strip_html_comments(txt)
        if clean_txt.count("!important") != imp_before:
            raise RuntimeError("index.html !important count changed after stripping HTML comments")
        fg_inputs = {
            "index.html": clean_txt.encode("utf-8"),
            "app.js": plain_map["app.js"].read_bytes(),
            "home-dock2.js": plain_map["home-dock2.js"].read_bytes(),
        }
        for name, raw in fg_inputs.items():
            blob = enc.encrypt(raw, fg_key)
            out_p = enc_dir / f"{name}.enc"
            out_p.write_bytes(blob)
            manifest_enc[f"enc/{name}.enc"] = {"bytes": len(blob), "sha256": sha256_hex(blob), "plain": name}
            enc_written += 1

        for name in C3D_FILES:
            raw = plain_map[name].read_bytes()
            blob = enc.encrypt(raw, d3_key)
            out_p = enc3d_dir / f"{name}.enc"
            out_p.write_bytes(blob)
            manifest_enc[f"enc3d/{name}.enc"] = {"bytes": len(blob), "sha256": sha256_hex(blob), "plain": f"enc3d/{name}"}
            enc_written += 1

    # 6. widget 图片：主 App Resources/widget/ 与扩展 Resources/（平铺供 SwiftUI 读取）
    widget_manifest: dict[str, dict] = {}
    (res_dir / "widget").mkdir(parents=True, exist_ok=True)
    for wp in widget_pngs:
        data = wp.read_bytes()
        (res_dir / "widget" / wp.name).write_bytes(data)
        (w_res_dir / wp.name).write_bytes(data)
        widget_manifest[f"widget/{wp.name}"] = {"bytes": len(data), "sha256": sha256_hex(data)}

    # 7. AppIcon 全尺寸
    icon_count = 0
    if not args.skip_icons:
        icon_count = generate_app_icons(icon_master, xcassets_dir)

    manifest = {
        "schema": 1,
        "mode": args.mode,
        "source": "apk_full/assets (read-only plaintext truth), apk_full/res/drawable-nodpi/widget_* (read-only)",
        "bundleResourceSubdir": "Resources",
        "indexHtmlBytes": idx_bytes,
        "isStubIndexHtml": False,
        "plainCount": len(manifest_plain),
        "encCount": len(manifest_enc),
        "widgetCount": len(widget_manifest),
        "appIconCount": icon_count,
        "fgKeySha256": sha256_hex(bytes.fromhex(FG_KEY_HEX)),
        "d3KeySha256": sha256_hex(bytes.fromhex(D3_KEY_HEX)),
        "plainFiles": manifest_plain,
        "encFiles": manifest_enc,
        "widgetFiles": widget_manifest,
    }
    (res_dir / "asset_manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8",
    )

    print(f"[OK] sync_assets 完成 mode={args.mode}")
    print(f"  明文业务资产: {len(manifest_plain)} -> {res_dir}")
    print(f"  密文资产(.enc): {len(manifest_enc)} (enc/=3, enc3d/=30)")
    print(f"  小组件 PNG: {len(widget_manifest)} (主 App widget/ + 扩展 Resources/)")
    print(f"  AppIcon 切片: {icon_count} -> {xcassets_dir / 'AppIcon.appiconset'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
