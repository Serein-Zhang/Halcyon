#!/bin/sh
set -eu

if [ "$#" -lt 1 ] || [ "$#" -gt 3 ] || { [ "$#" -eq 3 ] && [ "$3" != appstore ]; }; then
    echo "Usage: sh Scripts/build-intents-metadata.sh <app-path> [swiftpm-scratch-path] [appstore]" >&2
    exit 2
fi
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP=$1
SCRATCH=${2:-$ROOT/.build}
EDITION=${3:-direct}
CONFIG=${FANFOLD_BUILD_CONFIGURATION:-release}
[ -f "$APP/Contents/Info.plist" ] || { echo "Not an app bundle: $APP" >&2; exit 1; }
APP=$(CDPATH= cd -- "$APP" && pwd)
# FANFOLD_ARCHS (as in build-app.sh) selects the same products directory as the app's build.
ARCH_ARGS=
for arch in ${FANFOLD_ARCHS:-}; do ARCH_ARGS="$ARCH_ARGS --arch $arch"; done
# shellcheck disable=SC2086 # ARCH_ARGS holds whole words only.
BIN_DIR=$(swift build --package-path "$ROOT" --scratch-path "$SCRATCH" --configuration "$CONFIG" \
    $ARCH_ARGS --show-bin-path)
if [ -e "$BIN_DIR/MistCore.swiftmodule" ]; then
    MODULE_DIR=$BIN_DIR
elif [ -d "$BIN_DIR/Modules" ]; then
    MODULE_DIR=$BIN_DIR/Modules
else
    echo "Build the SereinFan product in $SCRATCH first" >&2; exit 1
fi
SDK=$(xcrun --sdk macosx --show-sdk-path)
DEVELOPER_DIR=${DEVELOPER_DIR:-$(xcode-select -p)}
TOOLCHAIN="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain"
XCODE_BUILD=$(xcodebuild -version | awk '/Build version/ { print $3; exit }')
# The metadata does not depend on the architecture; type-check for the first one built.
# shellcheck disable=SC2086
ARCH=$(printf '%s\n' ${FANFOLD_ARCHS:-$(uname -m)} | head -n 1)
case "$ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $ARCH" >&2; exit 1;; esac
WORK=$(mktemp -d "${TMPDIR:-/tmp}/fanfold-intents.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
PRIMARY="$ROOT/Sources/SereinFan/Intents/FanfoldIntents.swift"
find "$ROOT/Sources/SereinFan" -name '*.swift' -type f | sort > "$WORK/secondary.txt"
printf '%s\n' "$PRIMARY" > "$WORK/sources.txt"
printf '%s\n' '["AppIntent","AppShortcutsProvider","AppEnum"]' > "$WORK/protocols.json"
printf '%s\n' "$WORK/intents.swiftconstvalues" > "$WORK/const-values.txt"

# Compile only the primary intent file; other app sources are supplied for type checking.
# SwiftPM has already built MistCore and Brand in this scratch directory.
set -- -frontend -c -primary-file "$PRIMARY" -filelist "$WORK/secondary.txt" \
    -parse-as-library -module-name SereinFan -package-name sereinfan -swift-version 6 \
    -target "$ARCH-apple-macosx13.0" -sdk "$SDK" -I "$MODULE_DIR" \
    -Xcc "-fmodule-map-file=$ROOT/Sources/CSMC/include/module.modulemap" \
    -Xcc "-I$ROOT/Sources/CSMC/include" -F "$BIN_DIR" -D SWIFT_PACKAGE \
    -const-gather-protocols-file "$WORK/protocols.json" \
    -emit-const-values-path "$WORK/intents.swiftconstvalues" -o /dev/null
if [ "$CONFIG" = debug ]; then set -- "$@" -D DEBUG; fi
if [ "$EDITION" = appstore ]; then set -- "$@" -D APP_STORE -Xcc -DAPP_STORE; fi
xcrun swiftc "$@"
[ -s "$WORK/intents.swiftconstvalues" ] || { echo "Swift emitted no intent constant values" >&2; exit 1; }
xcrun appintentsmetadataprocessor \
    --output "$WORK/output" --toolchain-dir "$TOOLCHAIN" --module-name SereinFan \
    --sdk-root "$SDK" --xcode-version "$XCODE_BUILD" --platform-family macOS \
    --deployment-target 13.0 --target-triple "$ARCH-apple-macosx13.0" \
    --source-file-list "$WORK/sources.txt" --swift-const-vals-list "$WORK/const-values.txt"
[ -f "$WORK/output/Metadata.appintents/version.json" ] || {
    echo "Intent metadata processor did not produce Metadata.appintents" >&2; exit 1;
}
DEST="$APP/Contents/Resources/Metadata.appintents"
mkdir -p "$(dirname -- "$DEST")"
rm -rf "$DEST"
ditto "$WORK/output/Metadata.appintents" "$DEST"
for localization in "$ROOT"/Resources/Widget/*.lproj; do
    destination="$APP/Contents/Resources/$(basename "$localization")"
    for table in FanfoldIntents AppShortcuts; do
        [ -f "$localization/$table.strings" ] || continue
        mkdir -p "$destination"
        cp "$localization/$table.strings" "$destination/$table.strings"
    done
done
echo "Intent metadata: $DEST"
