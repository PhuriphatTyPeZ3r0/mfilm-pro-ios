#!/usr/bin/env python3
"""Syncs all 68 M-Film 33^3 Cineon .lut3d assets, film_catalog.json, and licenses
from the Android workspace into MFilmPro/Resources/ with strict SHA-256 verification."""

import hashlib
import json
import shutil
import sys
from pathlib import Path

ANDROID_ASSETS = Path(r"H:\My Drive\mfilm-pro-android\app\src\main\assets")
IOS_RESOURCES = Path(__file__).resolve().parent.parent / "MFilmPro" / "Resources"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def main() -> int:
    if not ANDROID_ASSETS.exists():
        print(f"ERROR: Android assets directory not found: {ANDROID_ASSETS}", file=sys.stderr)
        return 1

    IOS_RESOURCES.mkdir(parents=True, exist_ok=True)
    luts_dst = IOS_RESOURCES / "luts"
    licenses_dst = IOS_RESOURCES / "licenses"
    luts_dst.mkdir(parents=True, exist_ok=True)
    licenses_dst.mkdir(parents=True, exist_ok=True)

    # Copy catalog
    catalog_src = ANDROID_ASSETS / "film_catalog.json"
    catalog_dst = IOS_RESOURCES / "film_catalog.json"
    shutil.copy2(catalog_src, catalog_dst)

    # Copy licenses
    for lic in (ANDROID_ASSETS / "licenses").glob("*"):
        if lic.is_file():
            shutil.copy2(lic, licenses_dst / lic.name)

    catalog = json.loads(catalog_dst.read_text(encoding="utf-8"))
    if len(catalog) != 68:
        print(f"ERROR: Expected 68 stocks in catalog, got {len(catalog)}", file=sys.stderr)
        return 1

    verified = 0
    for entry in catalog:
        rel = entry["lutAsset"]  # e.g. "luts/portra400.lut3d"
        src = ANDROID_ASSETS / rel
        dst = IOS_RESOURCES / rel
        if not src.exists():
            print(f"ERROR: Missing LUT asset: {src}", file=sys.stderr)
            return 1
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(src, dst)

        src_hash = sha256_file(src)
        dst_hash = sha256_file(dst)
        if src_hash != dst_hash:
            print(f"ERROR: SHA-256 copy mismatch for {rel}", file=sys.stderr)
            return 1
        verified += 1

    print(f"SUCCESS: Synced and SHA-256 verified {verified}/68 M-Film 3D LUTs + catalog + licenses into {IOS_RESOURCES}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
