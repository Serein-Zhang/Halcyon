#!/bin/sh
# Renders the desktop widget off screen in every family, state, color scheme and rendering mode,
# in Chinese and English. Usage: sh Tests/HalcyonWidgetSnapshots/render.sh [output directory]
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:-"$ROOT/.build/widget-snapshots"}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd -P)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/WidgetSnapshots.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
/usr/bin/plutil -create xml1 "$APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string com.serein.halcyon.widget-snapshots "$APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string render "$APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleDevelopmentRegion -string zh-Hans "$APP/Contents/Info.plist"
for localization in "$ROOT"/Resources/Widget/*.lproj; do
    cp -R "$localization" "$APP/Contents/Resources/"
done
xcrun swiftc -swift-version 6 -sdk "$(xcrun --show-sdk-path)" \
    -target "$(uname -m)-apple-macosx14.0" -D HALCYON_WIDGET -D HALCYON_WIDGET_RENDER \
    -module-name HalcyonWidget "$ROOT/Sources/HalcyonApp/Integrations/Widget/WidgetBridge.swift" \
    "$ROOT/Sources/HalcyonWidget/HalcyonWidget.swift" "$ROOT/Tests/HalcyonWidgetSnapshots/main.swift" \
    -o "$APP/Contents/MacOS/render"
"$APP/Contents/MacOS/render" "$OUT" zh -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN
"$APP/Contents/MacOS/render" "$OUT" en -AppleLanguages '(en)' -AppleLocale en_US
printf 'Widget snapshots: %s\n' "$OUT"
