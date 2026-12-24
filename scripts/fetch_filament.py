# -*- coding: utf-8 -*-
"""
下载并安装官方 Google Filament iOS Metal 预编译发行包（供本地 macOS 与 GitHub Actions 使用）。

默认版本 1.74.0（与 Android 现网 filament-android-1.74.0.jar / gltfio-android-1.74.0.jar 严格同版本，
避免 car_native.glb 内嵌 filamat 材质二进制跨版本不兼容）。

发行包内库布局以官方 ios/CocoaPods/Filament.podspec 为准：头文件在 include/，二进制为 lib/*.xcframework。
本脚本自适应 tgz 顶层是否带单层目录前缀，最终统一落盘到 Vendor/filament/{include,lib}。
"""
from __future__ import annotations

import argparse
import hashlib
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
from pathlib import Path

IOS_DIR = Path(__file__).resolve().parents[1]

DEFAULT_VERSION = "1.74.0"
OFFICIAL_META = {
    "1.74.0": {
        "size": 31746882,
        "sha256": "880ed17b49b53b2b144e5a4ed5fc6a5766e4c0a613f58dd9d114408bd08f7fc4",
    }
}

# 依据 Filament v1.74.0 官方 ios/CocoaPods/Filament.podspec + 对 32 个 .a 二进制 Mach-O LC_SYMTAB 符号表依赖闭包实证得出
# （额外补上 podspec 表层未直接列出的隐藏依赖 libibl-lite、libmikktspace；剔除演示用 viewer/civetweb 与测试工具）
REQUIRED_XCFRAMEWORKS = [
    "libcamutils", "libfilameshio", "libgltfio_core", "libibl", "libuberarchive",
    "libdracodec", "libgeometry", "libibl-lite", "libktxreader", "libstb", "libuberzlib",
    "libbasis_transcoder", "libfilament", "libimage", "libmeshoptimizer", "libmikktspace",
    "libbackend", "libfilaflat", "libfilabridge", "libfilamat", "libshaders", "libsmol-v",
    "libutils", "libzstd",
]


def verify_installed(root: Path) -> bool:
    for name in REQUIRED_XCFRAMEWORKS:
        if not (root / "lib" / f"{name}.xcframework").is_dir():
            return False
    if not (root / "include" / "filament" / "Engine.h").is_file():
        return False
    if not (root / "include" / "gltfio" / "FilamentAsset.h").is_file():
        return False
    return True


def find_package_root(extract_dir: Path) -> Path:
    # 直接在解压根目录或任意深度的祖先里找同时含 lib/libfilament.xcframework 与 include/filament 的目录
    for cand in [extract_dir] + [p for p in sorted(extract_dir.rglob("libfilament.xcframework"))]:
        base = cand.parent.parent if cand.name.endswith(".xcframework") else cand
        if (base / "lib" / "libfilament.xcframework").is_dir() and (base / "include" / "filament").is_dir():
            return base
    raise RuntimeError("Could not locate lib/libfilament.xcframework and include/filament in extracted archive")


def download_with_retry(url: str, dest: Path, retries: int = 4) -> None:
    for attempt in range(1, retries + 1):
        try:
            print(f"[fetch_filament] downloading (attempt {attempt}/{retries}): {url}")
            curl = shutil.which("curl")
            if curl:
                subprocess.run(
                    [curl, "-fL", "--retry", "3", "--retry-delay", "3", "--connect-timeout", "30",
                     "-o", str(dest), url],
                    check=True,
                )
            else:
                with urllib.request.urlopen(url, timeout=120) as r, open(dest, "wb") as out:
                    shutil.copyfileobj(r, out)
            return
        except Exception as e:
            print(f"[fetch_filament] attempt {attempt} failed: {e}", file=sys.stderr)
            if attempt == retries:
                raise


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--version", default=DEFAULT_VERSION, help="Filament 版本号（不带 v 前缀），默认 1.74.0")
    ap.add_argument("--tgz", default=None, help="直接使用本地已下载的 tgz 文件（跳过下载）")
    ap.add_argument("--skip-if-present", action="store_true", help="若 Vendor/filament 已完整安装则跳过")
    ap.add_argument("--dest", default=str(IOS_DIR / "Vendor" / "filament"))
    args = ap.parse_args()

    dest = Path(args.dest).resolve()
    if args.skip_if_present and verify_installed(dest):
        print(f"[fetch_filament] already installed and verified: {dest}")
        return 0

    ver = str(args.version).lstrip("v")
    url = f"https://github.com/google/filament/releases/download/v{ver}/filament-v{ver}-ios.tgz"

    with tempfile.TemporaryDirectory(prefix="filament_ios_") as tmp:
        tmp_p = Path(tmp)
        tgz_path = Path(args.tgz).resolve() if args.tgz else (tmp_p / f"filament-v{ver}-ios.tgz")
        if not args.tgz:
            download_with_retry(url, tgz_path)

        meta = OFFICIAL_META.get(ver)
        if meta:
            sz = tgz_path.stat().st_size
            if sz != meta["size"]:
                raise RuntimeError(f"tgz size mismatch: {sz} != expected {meta['size']}")
            h = hashlib.sha256()
            with open(tgz_path, "rb") as f:
                for chunk in iter(lambda: f.read(1024 * 1024), b""):
                    h.update(chunk)
            got = h.hexdigest()
            if got.lower() != meta["sha256"].lower():
                raise RuntimeError(f"tgz sha256 mismatch: {got} != official {meta['sha256']}")
            print(f"[fetch_filament] official sha256 verified OK: {got}")

        extract_dir = tmp_p / "extract"
        extract_dir.mkdir(parents=True, exist_ok=True)
        with tarfile.open(tgz_path, "r:gz") as tf:
            tf.extractall(extract_dir, filter="data")

        pkg_root = find_package_root(extract_dir)
        if dest.exists():
            shutil.rmtree(dest)
        dest.mkdir(parents=True, exist_ok=True)
        shutil.copytree(pkg_root / "include", dest / "include")
        shutil.copytree(pkg_root / "lib", dest / "lib")

    if not verify_installed(dest):
        print("[fetch_filament] ERROR: installed package failed xcframework verification", file=sys.stderr)
        return 2

    installed = sorted(p.name for p in (dest / "lib").glob("*.xcframework"))
    print(f"[fetch_filament] SUCCESS Filament {ver} -> {dest} ({len(installed)} xcframeworks)")
    print("  installed xcframeworks:", ", ".join(installed))
    return 0


if __name__ == "__main__":
    sys.exit(main())
