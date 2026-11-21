#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
CONFIG=${1:-release}

case "$CONFIG" in
    debug|release) ;;
    *)
        printf 'Usage: sh Scripts/build-app.sh [debug|release]\n' >&2
        exit 2
        ;;
esac
if [ "$#" -gt 1 ]; then
    printf 'Usage: sh Scripts/build-app.sh [debug|release]\n' >&2
    exit 2
fi

BIN_DIR=$(swift build --package-path "$ROOT" --configuration "$CONFIG" --show-bin-path)
swift build --package-path "$ROOT" --configuration "$CONFIG"

APP="$ROOT/.build/Mistwhisper.app"
MACOS_DIR="$APP/Contents/MacOS"
RESOURCES_DIR="$APP/Contents/Resources"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_DIR/SereinFan" "$MACOS_DIR/SereinFan"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Local integrity only: no identity, Developer ID certificate or notarization.
/usr/bin/codesign --force --sign - "$APP"

printf '%s\n' "$APP"
