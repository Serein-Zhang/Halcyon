#!/bin/sh
# Checks a disk image made by build-dmg.sh without opening Finder: format, read-only mount,
# app + Applications symlink, volume icon, and the Finder metadata (.DS_Store window, icon
# positions, background alias/bookmark, HiDPI background). With an evidence folder it also writes
# dmg-background@2x.png and an offscreen approximation dmg-preview@2x.png (not a Finder capture).
#
#   sh Scripts/release/dmg-check.sh <image.dmg> [evidence folder]
set -eu

fail() {
    printf 'dmg-check: FAIL %s\n' "$1" >&2
    exit 1
}
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || fail "usage: sh Scripts/release/dmg-check.sh <image.dmg> [evidence folder]"
DMG=$1
EVIDENCE=${2:-}
[ -f "$DMG" ] || fail "$DMG does not exist"

. "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/dmg-common.sh"

WORK=$(CDPATH= cd -- "$(mktemp -d "${TMPDIR:-/tmp}/halcyon-dmg-check.XXXXXX")" && pwd -P)
MOUNT="$WORK/mount"
cleanup() {
    dmg_detach "$MOUNT" || printf 'dmg-check: could not detach %s\n' "$MOUNT" >&2
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

hdiutil verify -quiet "$DMG" || fail "hdiutil verify rejected the image"
FORMAT=$({ diskutil image info "$DMG" 2>/dev/null || hdiutil imageinfo "$DMG" 2>/dev/null; } \
    | awk -F': ' '$1 == "Image Format" || $1 == "Format" {print $2; exit}')
[ "$FORMAT" = UDZO ] || fail "image format is $FORMAT, expected UDZO (compressed, read-only)"
echo "ok   hdiutil verify; format UDZO"

TOOL="$WORK/dmg-layout"
dmg_compile_tool "$TOOL" || fail "could not compile the layout tool"
dmg_attach "$DMG" "$MOUNT" -readonly || fail "the image does not mount"
echo "ok   mounts read-only"
if touch "$MOUNT/.write-probe" 2>/dev/null; then fail "the mounted volume is writable"; fi

APPS=$(find "$MOUNT" -maxdepth 1 -name '*.app' -type d)
[ "$(printf '%s\n' "$APPS" | grep -c .)" -eq 1 ] || fail "expected exactly one .app at the volume root"
APP_NAME=$(basename -- "$APPS")
[ -f "$MOUNT/$APP_NAME/Contents/Info.plist" ] || fail "$APP_NAME has no Contents/Info.plist"
[ -L "$MOUNT/Applications" ] || fail "Applications is not a symlink"
[ "$(readlink "$MOUNT/Applications")" = /Applications ] || fail "Applications points to $(readlink "$MOUNT/Applications")"
echo "ok   $APP_NAME and Applications -> /Applications"
UNEXPECTED=$(cd "$MOUNT" && ls -A | grep -v -x -e "$APP_NAME" -e Applications -e .background -e .DS_Store -e .VolumeIcon.icns || true)
[ -z "$UNEXPECTED" ] || fail "unexpected items at the volume root: $UNEXPECTED"
[ -f "$MOUNT/.VolumeIcon.icns" ] || fail "no .VolumeIcon.icns"
FLAGS=$(xattr -px com.apple.FinderInfo "$MOUNT" 2>/dev/null | tr -d ' \n' | cut -c17-18)
[ "$FLAGS" = 04 ] || fail "volume root lacks the custom-icon Finder flag"
echo "ok   volume icon set; no stray items at the root"

"$TOOL" inspect "$MOUNT" "$APP_NAME" || fail "Finder metadata check failed"
if [ -n "$EVIDENCE" ]; then
    "$TOOL" preview "$MOUNT" "$APP_NAME" "$EVIDENCE" || fail "could not write evidence images"
fi
echo "dmg-check: all checks passed for $DMG"
