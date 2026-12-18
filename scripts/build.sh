#!/bin/bash
# Builds Ktav.app from source.
#
#   ./scripts/build.sh              build into ./build/Ktav.app
#   ./scripts/build.sh --install    build and copy to /Applications
#   ./scripts/build.sh --universal  Apple Silicon + Intel binary (needs full Xcode)
#   ./scripts/build.sh --debug      debug build
#
# Requirements: macOS 13 Ventura or newer and Apple's Command Line Tools
# (install with:  xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG=release
INSTALL=0
ARCH_FLAGS=()
for arg in "$@"; do
  case "${arg}" in
    --install) INSTALL=1 ;;
    --debug) CONFIG=debug ;;
    --universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "Unknown option: ${arg}"; exit 1 ;;
  esac
done

if [[ "$(uname)" != "Darwin" ]]; then
  echo "Ktav is a macOS app; run this script on a Mac."; exit 1
fi
# /usr/bin/swift exists on every Mac (it is a stub), so ask xcode-select whether the tools are installed.
if ! xcode-select -p >/dev/null 2>&1 || ! command -v swift >/dev/null 2>&1; then
  echo "Apple's Command Line Tools are missing. Install them first:"
  echo "    xcode-select --install"
  exit 1
fi
MACOS_MAJOR=$(sw_vers -productVersion | cut -d. -f1)
if (( MACOS_MAJOR < 13 )); then
  echo "Ktav needs macOS 13 (Ventura) or newer. This Mac runs $(sw_vers -productVersion)."; exit 1
fi

echo "==> Compiling (${CONFIG})..."
swift build -c "${CONFIG}" --product Ktav ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN_DIR=$(swift build -c "${CONFIG}" --show-bin-path ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"})

APP=build/Ktav.app
echo "==> Assembling ${APP}..."
rm -rf "${APP}"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "${BIN_DIR}/Ktav" "${APP}/Contents/MacOS/Ktav"
cp Resources/Info.plist "${APP}/Contents/Info.plist"
printf 'APPL????' > "${APP}/Contents/PkgInfo"
cp -R Resources/en.lproj Resources/he.lproj "${APP}/Contents/Resources/"
cp README.md "${APP}/Contents/Resources/README.md"
[[ -f README.he.md ]] && cp README.he.md "${APP}/Contents/Resources/README.he.md"

echo "==> Building icon..."
ICONSET=build/AppIcon.iconset
rm -rf "${ICONSET}"; mkdir -p "${ICONSET}"
for size in 16 32 128 256 512; do
  sips -z ${size} ${size} Resources/AppIcon.png --out "${ICONSET}/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "${ICONSET}/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "${ICONSET}" -o "${APP}/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad-hoc, for this Mac)..."
xattr -cr "${APP}"   # Finder info / quarantine attributes from copied files would make codesign fail
codesign --force --deep --sign - "${APP}"

if (( INSTALL )); then
  echo "==> Installing to /Applications..."
  rm -rf /Applications/Ktav.app
  cp -R "${APP}" /Applications/
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Ktav.app || true
  echo "OK: Installed. Open it from Launchpad / Applications, or run:  open /Applications/Ktav.app"
else
  echo "OK: Built ${APP} - run it with:  open ${APP}"
  echo "  (use --install to copy it to /Applications)"
fi
