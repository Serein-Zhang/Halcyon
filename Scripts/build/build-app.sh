#!/bin/sh
# Builds and signs .build/Halcyon.app.
#
#   sh Scripts/build/build-app.sh [debug|release]     (default: release)
#
# Environment:
#   HALCYON_SIGN_IDENTITY        codesign identity, e.g. "Developer ID Application: … (TEAMID)";
#                                adds a secure timestamp. Unset: use an available Developer ID,
#                                local "Halcyon Local Signing" identity, or ad-hoc, in that order.
#   HALCYON_ARCHS                "arm64 x86_64" for a universal build (default: this Mac's).
#   HALCYON_TEAM_ID              signing team, which names the widget's app group; when unset, the
#                                identity's "(TEAMID)" suffix.
#   HALCYON_APP_GROUP_ID, HALCYON_LOCAL_WIDGET_GROUP, HALCYON_WIDGET_PROVISIONING_PROFILE
#                                passed to Scripts/build/build-widget.sh. A locally signed build without
#                                a Team ID defaults to HALCYON_LOCAL_WIDGET_GROUP=1.
#   HALCYON_UPDATE_FEED_URL      optional HTTPS Sparkle feed; unset disables updates in the bundle.
#   HALCYON_UPDATE_CHANNEL       stable|beta (default: stable).
# Key material never lives in the repository (docs/release/RELEASING.md).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
CONFIG=${1:-release}
PLIST=/usr/libexec/PlistBuddy

usage() {
    printf 'Usage: sh Scripts/build/build-app.sh [debug|release]\n' >&2
    exit 2
}
fail() {
    printf 'build-app: %s\n' "$1" >&2
    exit 1
}
[ "$#" -le 1 ] || usage
case "$CONFIG" in debug|release) ;; *) usage ;; esac
[ -z "${HALCYON_PROVISIONING_PROFILE:-}" ] \
    || fail "HALCYON_PROVISIONING_PROFILE is not supported for this build"
[ -d "$ROOT/Resources/App/ExtensionTemplate" ] \
    || fail "ExtensionTemplate missing at $ROOT/Resources/App/ExtensionTemplate"
UPDATE_CONFIG="$SCRIPT_DIR/update-config.py"
python3 "$UPDATE_CONFIG" validate-build
APP_NAME=Halcyon
BUNDLE_ID=com.serein.halcyon
SCRATCH="$ROOT/.build"
PRODUCTS="Halcyon HalcyonHelper"
APP="$ROOT/.build/$APP_NAME.app"

# Several --arch flags make SwiftPM produce universal binaries in one bin directory. Without
# HALCYON_ARCHS no --arch is passed, so products are shared with `swift build`.
ARCH_ARGS=
for arch in ${HALCYON_ARCHS:-}; do
    case "$arch" in arm64|x86_64) ARCH_ARGS="$ARCH_ARGS --arch $arch" ;; *) fail "unsupported architecture: $arch" ;; esac
done
for product in $PRODUCTS; do
    # shellcheck disable=SC2086 # ARCH_ARGS holds whole words only.
    swift build --package-path "$ROOT" --scratch-path "$SCRATCH" --configuration "$CONFIG" \
        $ARCH_ARGS --product "$product"
done
# shellcheck disable=SC2086
BIN_DIR=$(swift build --package-path "$ROOT" --scratch-path "$SCRATCH" --configuration "$CONFIG" \
    $ARCH_ARGS --show-bin-path)
# install_binary <product> <destination>. SwiftPM also records rpaths into this machine's
# toolchain and build directory; those absolute paths are dropped so customers' Macs search only
# the system and the bundle. Release binaries also lose their debug map and local symbols, which
# name this machine's build paths; their dSYMs go to .build/<app name>.dSYMs for symbolication.
install_binary() {
    cp "$BIN_DIR/$1" "$2"
    for arch in ${HALCYON_ARCHS:-}; do
        xcrun lipo "$2" -verify_arch "$arch" || fail "$1 was not built for $arch"
    done
    xcrun otool -l "$2" | awk '$1 == "path" { sub(/^ *path /, ""); sub(/ \(offset [0-9]+\)$/, ""); print }' \
        | sort -u | while IFS= read -r rpath; do
            case "$rpath" in
                /usr/lib/swift | @*) ;;
                /*) xcrun install_name_tool -delete_rpath "$rpath" "$2" 2>"$WORK/rpath.log" \
                    || { cat "$WORK/rpath.log" >&2; fail "cannot remove rpath $rpath from $1"; } ;;
            esac
        done
    if [ "$CONFIG" = release ]; then
        mkdir -p "$WORK/dSYMs"
        xcrun dsymutil "$BIN_DIR/$1" -o "$WORK/dSYMs/$1.dSYM" 2>"$WORK/dsymutil.log" \
            || { cat "$WORK/dsymutil.log" >&2; fail "cannot create the dSYM of $1"; }
        xcrun strip -S -x "$2" 2>"$WORK/strip.log" || { cat "$WORK/strip.log" >&2; fail "cannot strip $1"; }
    fi
}

# Assemble in a staging directory and move into place only once signed and verified, so a failed
# build never leaves a half-written bundle and a running copy keeps its own files.
WORK=$(mktemp -d "$ROOT/.build/.$APP_NAME.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
STAGE="$WORK/$APP_NAME.app"
CONTENTS="$STAGE/Contents"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources"
install_binary Halcyon "$CONTENTS/MacOS/Halcyon"

cp "$ROOT/Resources/App/Info.plist" "$CONTENTS/Info.plist"
python3 "$UPDATE_CONFIG" configure-plist "$CONTENTS/Info.plist"
[ "$("$PLIST" -c 'Print :CFBundleIdentifier' "$CONTENTS/Info.plist")" = "$BUNDLE_ID" ] \
    || fail "Info.plist bundle identifier is not $BUNDLE_ID"
/usr/bin/plutil -lint -s "$CONTENTS/Info.plist"
cp "$ROOT/Resources/App/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
ditto "$ROOT/Resources/App/ExtensionTemplate" "$CONTENTS/Resources/ExtensionTemplate"
for localization in "$ROOT"/Resources/App/Localization/*.lproj; do
    [ -d "$localization" ] || continue
    ditto "$localization" "$CONTENTS/Resources/$(basename "$localization")"
done

HELPER="$CONTENTS/Library/LaunchServices/com.serein.halcyon.helper"
mkdir -p "$(dirname -- "$HELPER")" "$CONTENTS/Frameworks"
install_binary HalcyonHelper "$HELPER"
SPARKLE_SOURCE="$BIN_DIR/Sparkle.framework"
[ -d "$SPARKLE_SOURCE" ] || fail "Sparkle.framework missing at $SPARKLE_SOURCE"
SPARKLE="$CONTENTS/Frameworks/Sparkle.framework"
ditto "$SPARKLE_SOURCE" "$SPARKLE"
# Sparkle's XPC services serve sandboxed hosts only; Sparkle documents removing them otherwise
# (sparkle-project.org/documentation/sandboxing, "Removing XPC Services"). Headers and module
# maps are build inputs, not runtime files.
for item in XPCServices Headers PrivateHeaders Modules; do
    rm -rf "${SPARKLE:?}/Versions/B/$item" "${SPARKLE:?}/$item"
done
# MIT and bundled BSD/zlib notices travel with the binary.
cp "$SCRATCH/artifacts/sparkle/Sparkle/LICENSE" "$CONTENTS/Resources/Sparkle-LICENSE.txt"
cp "$ROOT/LICENSE" "$ROOT/THIRD_PARTY_NOTICES.md" "$CONTENTS/Resources/"
# Only libraries embedded above may load through @rpath; anything else would resolve on this Mac
# but be missing on customers' Macs.
for library in $(xcrun otool -L "$CONTENTS/MacOS/Halcyon" | awk 'NR > 1 && $1 ~ /^@rpath\// { print $1 }'); do
    case "$library" in
        @rpath/Sparkle.framework/*) ;;
        *) fail "Halcyon loads $library, which this bundle does not embed" ;;
    esac
done

SIGN_ENTITLEMENTS="$WORK/entitlements.plist"
cp "$ROOT/Resources/App/Halcyon.entitlements" "$SIGN_ENTITLEMENTS"

# Signing identity: HALCYON_SIGN_IDENTITY if set; otherwise, the first valid "Developer ID
# Application" identity in the keychains (set HALCYON_LOCAL_SIGNING=1 to skip it);
# otherwise the optional local self-signed "Halcyon Local Signing" identity (see docs/release/RELEASING.md),
# so rebuilds keep the same designated requirement and the installed helper keeps accepting the
# app; otherwise ad-hoc ("-").
if [ -z "${HALCYON_SIGN_IDENTITY:-}" ] && [ -z "${HALCYON_LOCAL_SIGNING:-}" ]; then
    HALCYON_SIGN_IDENTITY=$(/usr/bin/security find-identity -v -p codesigning \
        | awk -F'"' '/"Developer ID Application: / { print $2; exit }')
fi
SIGN_IDENTITY=${HALCYON_SIGN_IDENTITY:-}
LOCAL_KEYCHAIN="$HOME/Library/Keychains/halcyon-dev-signing.keychain-db"
LOCAL_PASSWORD="$HOME/Library/Application Support/Halcyon/dev-signing/keychain-password"
if [ -z "$SIGN_IDENTITY" ] && [ -f "$LOCAL_KEYCHAIN" ] && [ -f "$LOCAL_PASSWORD" ]; then
    /usr/bin/security unlock-keychain -p "$(cat "$LOCAL_PASSWORD")" "$LOCAL_KEYCHAIN" 2>/dev/null \
        || fail "cannot unlock $LOCAL_KEYCHAIN with the saved password. Fix the local signing setup (docs/release/RELEASING.md, 本地签名) or set HALCYON_SIGN_IDENTITY=- for an ad-hoc build (the installed helper then asks to be updated)."
    SIGN_IDENTITY=$(/usr/bin/security find-identity -p codesigning "$LOCAL_KEYCHAIN" \
        | awk '/"Halcyon Local Signing"/ { print $2; exit }')
fi
SIGN_IDENTITY=${SIGN_IDENTITY:--}
# Local signatures (HALCYON_SIGN_IDENTITY unset or "-") have no Team ID and no secure timestamp.
if [ -z "${HALCYON_SIGN_IDENTITY:-}" ] || [ "$SIGN_IDENTITY" = - ]; then
    LOCAL_SIGNATURE=1
    TIMESTAMP=--timestamp=none
else
    LOCAL_SIGNATURE=
    TIMESTAMP=--timestamp
fi
# Library validation, part of the Hardened Runtime, maps a framework only when its Team ID matches
# the process's. Local signatures have none, so a local build could not load Sparkle; only those
# builds turn library validation off. Developer ID builds keep it (one team signs both).
if [ -n "$LOCAL_SIGNATURE" ]; then
    "$PLIST" -c 'Add :com.apple.security.cs.disable-library-validation bool true' "$SIGN_ENTITLEMENTS"
fi

# App Intents metadata and the widget extension go in before the app is signed. The widget script
# signs the extension and extends SIGN_ENTITLEMENTS with the shared app group.
TEAM_ID=${HALCYON_TEAM_ID:-}
if [ -z "$TEAM_ID" ] && [ -z "$LOCAL_SIGNATURE" ]; then
    # Apple certificate names end in "(TEAMID)"; other identities need HALCYON_TEAM_ID.
    TEAM_ID=$(printf '%s\n' "$SIGN_IDENTITY" | sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p')
fi
# A local build without a Team ID shares data with its widget through a development-only app group;
# Team ID builds never use it.
if [ -n "$LOCAL_SIGNATURE" ] && [ -z "$TEAM_ID" ] \
    && [ -z "${HALCYON_APP_GROUP_ID:-}" ]; then
    LOCAL_WIDGET_GROUP=${HALCYON_LOCAL_WIDGET_GROUP:-1}
else
    LOCAL_WIDGET_GROUP=${HALCYON_LOCAL_WIDGET_GROUP:-0}
fi
HALCYON_BUILD_CONFIGURATION="$CONFIG" \
    sh "$SCRIPT_DIR/build-intents-metadata.sh" "$STAGE" "$SCRATCH"
HALCYON_TEAM_ID="$TEAM_ID" HALCYON_LOCAL_WIDGET_GROUP="$LOCAL_WIDGET_GROUP" \
    HALCYON_HOST_ENTITLEMENTS="$SIGN_ENTITLEMENTS" HALCYON_CODESIGN_TIMESTAMP="$TIMESTAMP" \
    sh "$SCRIPT_DIR/build-widget.sh" "$STAGE" "$SIGN_IDENTITY"
mv "$CONTENTS/Resources/HalcyonWidgetHost.entitlements" "$SIGN_ENTITLEMENTS"

# Every executable gets the Hardened Runtime, which notarization requires. Nested code is signed
# before the bundle that seals it.
sign() {
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "$TIMESTAMP" "$@"
}
sign --identifier com.serein.halcyon.helper "$HELPER"
sign "$SPARKLE/Versions/B/Autoupdate"
sign "$SPARKLE/Versions/B/Updater.app"
sign "$SPARKLE"
sign --entitlements "$SIGN_ENTITLEMENTS" "$STAGE"
/usr/bin/codesign --verify --deep --strict "$STAGE"
if [ -z "$LOCAL_SIGNATURE" ] \
    && /usr/bin/codesign -dv "$STAGE" 2>&1 | grep -q '^TeamIdentifier=not set'; then
    fail "$SIGN_IDENTITY has no Team ID, so library validation would refuse Sparkle at launch. Use a Developer ID identity, or leave HALCYON_SIGN_IDENTITY unset for a local build."
fi

rm -rf "$APP" "$ROOT/.build/$APP_NAME.dSYMs"
mv "$STAGE" "$APP"
[ "$CONFIG" != release ] || mv "$WORK/dSYMs" "$ROOT/.build/$APP_NAME.dSYMs"
printf '%s\n' "$APP"
