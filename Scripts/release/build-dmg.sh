#!/bin/sh
# Lays out a compressed, read-only installer disk image for Halcyon without Finder or AppleScript.
#
#   sh Scripts/release/build-dmg.sh <Halcyon.app> <output.dmg> <volume name>
#
# The image holds the app, an Applications symlink, a hidden HiDPI background with the bilingual
# drag instruction, the app's icon as the volume icon, and a .DS_Store written offscreen by
# dmg-layout.swift (window size, hidden bars, icon positions, background alias + bookmark).
# Signing, notarization and stapling are the caller's job: sign the app before this script and
# the resulting .dmg after it. Check the result with: sh Scripts/release/dmg-check.sh <output.dmg>
set -eu

fail() {
    printf 'build-dmg: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 3 ] || fail "usage: sh Scripts/release/build-dmg.sh <Halcyon.app> <output.dmg> <volume name>"
APP=${1%/}
OUT=$2
VOLUME_NAME=$3

. "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/dmg-common.sh"

[ -d "$APP" ] && [ -f "$APP/Contents/Info.plist" ] || fail "$APP is not an application bundle"
case "$APP" in *.app) ;; *) fail "$APP does not end in .app" ;; esac
case "$OUT" in *.dmg) ;; *) fail "$OUT does not end in .dmg" ;; esac
[ ! -e "$OUT" ] || fail "$OUT already exists; move it away first"
OUT_DIR=$(dirname -- "$OUT")
[ -d "$OUT_DIR" ] || fail "output folder $OUT_DIR does not exist"
case "$VOLUME_NAME" in
    "" | *[/:]*) fail "the volume name must be non-empty and contain neither '/' nor ':'" ;;
esac
APP_NAME=$(basename -- "$APP")
[ "$APP_NAME" != Applications ] || fail "the app bundle cannot be named Applications"

PLIST=/usr/libexec/PlistBuddy
MINIMUM_SYSTEM=$("$PLIST" -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist" 2>/dev/null || true)
ICON_FILE=$("$PLIST" -c 'Print :CFBundleIconFile' "$APP/Contents/Info.plist" 2>/dev/null || true)
case "$ICON_FILE" in "" | *.icns) ;; *) ICON_FILE="$ICON_FILE.icns" ;; esac

WORK=$(CDPATH= cd -- "$(mktemp -d "${TMPDIR:-/tmp}/halcyon-dmg.XXXXXX")" && pwd -P)
MOUNT="$WORK/mount"
cleanup() {
    dmg_detach "$MOUNT" || printf 'build-dmg: could not detach %s; detach it with hdiutil detach\n' "$MOUNT" >&2
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

TOOL="$WORK/dmg-layout"
dmg_compile_tool "$TOOL" || fail "could not compile the layout tool"

STAGE="$WORK/stage"
mkdir -p "$STAGE/.background"
ditto "$APP" "$STAGE/$APP_NAME"
ln -s /Applications "$STAGE/Applications"
"$TOOL" background "$STAGE/.background/background.tiff" "$VOLUME_NAME" "$MINIMUM_SYSTEM"
if [ -n "$ICON_FILE" ] && [ -f "$APP/Contents/Resources/$ICON_FILE" ]; then
    cp "$APP/Contents/Resources/$ICON_FILE" "$STAGE/.VolumeIcon.icns"
fi

# Room for the payload plus HFS+ overhead and the .DS_Store; the compressed copy drops the slack.
PAYLOAD_KB=$(du -sk "$STAGE" | awk '{print $1}')
RW="$WORK/layout.dmg"
hdiutil create -quiet -size "$((PAYLOAD_KB + PAYLOAD_KB / 5 + 16384))k" -fs HFS+ \
    -volname "$VOLUME_NAME" -layout GPTSPUD "$RW"
dmg_attach "$RW" "$MOUNT" -readwrite
ditto "$STAGE" "$MOUNT"
"$TOOL" ds-store "$MOUNT" "$APP_NAME"
if [ -f "$MOUNT/.VolumeIcon.icns" ]; then
    # FinderInfo flags kHasCustomIcon (0x0400) on the volume root.
    xattr -wx com.apple.FinderInfo \
        0000000000000000040000000000000000000000000000000000000000000000 "$MOUNT"
fi
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
sync
dmg_detach "$MOUNT" || fail "could not detach the layout volume"

hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT"
hdiutil verify -quiet "$OUT" || fail "hdiutil verify rejected $OUT"
printf 'build-dmg: wrote %s\n' "$OUT"
