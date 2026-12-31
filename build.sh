#!/bin/bash
# Bygger "build/Till Markdown.app". Kräver Xcode och Homebrews python@3.14.
set -euo pipefail
cd "$(dirname "$0")"
PY=/opt/homebrew/bin/python3.14
APP="build/Till Markdown.app"
RES="$APP/Contents/Resources"

if ! cmp -s engine/requirements.txt build/site-packages/.requirements; then
  rm -rf build/site-packages
  "$PY" -m pip install -q --disable-pip-version-check --no-deps --only-binary=:all: --target build/site-packages -r engine/requirements.txt
  "$PY" -m compileall -q -j 4 build/site-packages >/dev/null || true
  cp engine/requirements.txt build/site-packages/.requirements
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$RES/engine"
cp Info.plist "$APP/Contents/"
cp engine/*.py "$RES/engine/"
cp -Rcp build/site-packages "$RES/engine/site-packages"
"$PY" -m compileall -q "$RES"/engine/*.py >/dev/null || true
swiftc -swift-version 5 -O -target arm64-apple-macos14 Sources/*.swift -o "$APP/Contents/MacOS/Till Markdown"

if [ ! -f build/AppIcon.icns ]; then
  rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
  for s in 16 32 128 256 512; do
    sips -s format png -z $s $s icon.svg --out "build/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
    sips -s format png -z $((s*2)) $((s*2)) icon.svg --out "build/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$RES/"
codesign --force --sign - "$APP"
echo "Klar: $PWD/$APP"
