#!/usr/bin/env bash
set -euo pipefail

IPA_PATH="${1:-MFilmPro-iPhoneSE2020-Unsigned.ipa}"
if [[ ! -f "$IPA_PATH" ]]; then
  echo "ERROR: IPA not found at $IPA_PATH" >&2
  exit 1
fi

TMP_DIR=$(mktemp -d)
trap 'rm -rf "$TMP_DIR"' EXIT
unzip -q "$IPA_PATH" -d "$TMP_DIR"

APP_DIR="$TMP_DIR/Payload/MFilmPro.app"
BIN_PATH="$APP_DIR/MFilmPro"
PLIST_PATH="$APP_DIR/Info.plist"

[[ -d "$APP_DIR" ]] || { echo "ERROR: Missing Payload/MFilmPro.app"; exit 1; }
[[ -f "$BIN_PATH" ]] || { echo "ERROR: Missing MFilmPro executable"; exit 1; }
[[ -f "$PLIST_PATH" ]] || { echo "ERROR: Missing Info.plist"; exit 1; }

ARCHS=$(lipo -info "$BIN_PATH")
echo "Binary archs: $ARCHS"
echo "$ARCHS" | grep -q "arm64" || { echo "ERROR: Binary is not arm64"; exit 1; }

LUT_COUNT=$(find "$APP_DIR/luts" -maxdepth 1 -name '*.lut3d' | wc -l | tr -d ' ')
echo "Bundled 3D LUT count: $LUT_COUNT"
[[ "$LUT_COUNT" -eq 68 ]] || { echo "ERROR: Expected 68 LUTs, found $LUT_COUNT"; exit 1; }

[[ -f "$APP_DIR/film_catalog.json" ]] || { echo "ERROR: Missing film_catalog.json"; exit 1; }
[[ -f "$APP_DIR/default.metallib" ]] || { echo "ERROR: Missing compiled Metal shader library default.metallib"; exit 1; }
[[ -f "$APP_DIR/Assets.car" ]] || { echo "ERROR: Missing compiled Asset Catalog Assets.car (AppIcon)"; exit 1; }

/usr/libexec/PlistBuddy -c "Print :CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName" "$PLIST_PATH"
/usr/libexec/PlistBuddy -c "Print :NSCameraUsageDescription" "$PLIST_PATH" >/dev/null
/usr/libexec/PlistBuddy -c "Print :NSPhotoLibraryAddUsageDescription" "$PLIST_PATH" >/dev/null

# Ensure no paid-only embedded provisioning profile or restricted entitlements break free Apple ID sideloading
if [[ -f "$APP_DIR/embedded.mobileprovision" ]]; then
  echo "ERROR: Unexpected embedded.mobileprovision in unsigned IPA" >&2
  exit 1
fi

SIZE_MB=$(du -m "$IPA_PATH" | cut -f1)
echo "SUCCESS: Verified $IPA_PATH (${SIZE_MB} MB, arm64, 68 LUTs, default.metallib, Sideload-ready!)"
