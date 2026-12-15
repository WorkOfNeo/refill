#!/bin/bash
# Builds build/Refill.app.
#   scripts/build.sh               for this Mac
#   scripts/build.sh --universal   for Apple silicon and Intel
#   scripts/build.sh --install     also copies it to /Applications and opens it
#
# macOS ties the Accessibility permission to the signature. An ad hoc signature changes with
# every build, so you would have to allow Refill again each time. Set REFILL_SIGN_IDENTITY to
# a code signing certificate in your keychain (a self-signed one will do) to keep it.
set -euo pipefail
cd "$(dirname "$0")/.."
ARCHS=("$(uname -m)"); INSTALL=0
for arg in "$@"; do
  case "$arg" in
    --universal) ARCHS=(arm64 x86_64) ;;
    --install) INSTALL=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

BINARIES=()
for arch in "${ARCHS[@]}"; do
  swift build -c release --product Refill --triple "$arch-apple-macosx14.0" --scratch-path ".build/$arch"
  BINARIES+=(".build/$arch/release/Refill")
done

APP=build/Refill.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/Refill"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cp demo/index.html "$APP/Contents/Resources/demo.html"
if [ -n "${REFILL_VERSION:-}" ]; then
  plutil -replace CFBundleShortVersionString -string "$REFILL_VERSION" "$APP/Contents/Info.plist"
fi
codesign --force --options runtime --sign "${REFILL_SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Refill"))"

if [ "$INSTALL" = 1 ]; then
  pkill -x Refill 2>/dev/null && sleep 0.5 || true
  rm -rf /Applications/Refill.app
  cp -R "$APP" /Applications/Refill.app
  open /Applications/Refill.app
  echo "Installed /Applications/Refill.app"
fi
