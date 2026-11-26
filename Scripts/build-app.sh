#!/bin/sh
# Builds and signs .build/Fanfold.app (direct) or .build/Fanfold-AppStore.app (appstore).
#
#   sh Scripts/build-app.sh [debug|release] [direct|appstore]     (default: release direct)
#
# Environment (all optional):
#   FANFOLD_SIGN_IDENTITY        codesign identity, e.g. "Developer ID Application: … (TEAMID)" or
#                                "Apple Distribution: … (TEAMID)"; adds a secure timestamp. Unset:
#                                the local "Fanfold Local Signing" identity if present, else ad-hoc.
#   FANFOLD_PROVISIONING_PROFILE appstore only: profile to embed; its application and team
#                                identifiers are added to the signing entitlements.
#   FANFOLD_ARCHS                "arm64 x86_64" for a universal build (default: this Mac's).
#   FANFOLD_TEAM_ID              signing team, which names the widget's app group; when unset, the
#                                profile's team or the identity's "(TEAMID)" suffix.
#   FANFOLD_APP_GROUP_ID, FANFOLD_LOCAL_WIDGET_GROUP, FANFOLD_WIDGET_PROVISIONING_PROFILE
#                                passed to Scripts/build-widget.sh. A locally signed direct build
#                                without a Team ID defaults to FANFOLD_LOCAL_WIDGET_GROUP=1.
# Key material never lives in the repository (docs/RELEASING.md).
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
CONFIG=${1:-release}
EDITION=${2:-direct}
PLIST=/usr/libexec/PlistBuddy

usage() {
    printf 'Usage: sh Scripts/build-app.sh [debug|release] [direct|appstore]\n' >&2
    exit 2
}
fail() {
    printf 'build-app: %s\n' "$1" >&2
    exit 1
}
[ "$#" -le 2 ] || usage
case "$CONFIG" in debug|release) ;; *) usage ;; esac

# The App Store edition compiles with APP_STORE (Swift and C), which leaves out the helper,
# installer, fan control, licensing and Sparkle code. It builds in its own scratch directory, so
# switching editions never rebuilds the other one, and links with -dead_strip_dylibs, so the
# unused Sparkle product leaves no load command behind. "$@" holds the extra build flags.
case "$EDITION" in
    direct)
        APP_NAME=Fanfold
        BUNDLE_ID=com.serein.fanfold
        INFO_EDITION=Info-Direct.plist
        ENTITLEMENTS=Fanfold-Direct.entitlements
        SCRATCH="$ROOT/.build"
        PRODUCTS="SereinFan SereinFanHelper"
        set --
        ;;
    appstore)
        APP_NAME=Fanfold-AppStore
        BUNDLE_ID=com.serein.fanfold.appstore
        INFO_EDITION=Info-AppStore.plist
        ENTITLEMENTS=Fanfold-AppStore.entitlements
        SCRATCH="$ROOT/.build/appstore"
        PRODUCTS="SereinFan"
        set -- -Xswiftc -DAPP_STORE -Xcc -DAPP_STORE -Xlinker -dead_strip_dylibs
        ;;
    *) usage ;;
esac
[ "$EDITION" = appstore ] || [ -z "${FANFOLD_PROVISIONING_PROFILE:-}" ] \
    || fail "FANFOLD_PROVISIONING_PROFILE applies to the appstore edition only"
APP="$ROOT/.build/$APP_NAME.app"

# Several --arch flags make SwiftPM produce universal binaries in one bin directory. Without
# FANFOLD_ARCHS no --arch is passed, so the direct edition shares its products with `swift build`.
ARCH_ARGS=
for arch in ${FANFOLD_ARCHS:-}; do
    case "$arch" in arm64|x86_64) ARCH_ARGS="$ARCH_ARGS --arch $arch" ;; *) fail "unsupported architecture: $arch" ;; esac
done
for product in $PRODUCTS; do
    # shellcheck disable=SC2086 # ARCH_ARGS holds whole words only.
    swift build --package-path "$ROOT" --scratch-path "$SCRATCH" --configuration "$CONFIG" \
        $ARCH_ARGS --product "$product" "$@"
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
    for arch in ${FANFOLD_ARCHS:-}; do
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
install_binary SereinFan "$CONTENTS/MacOS/SereinFan"

cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
# PlistBuddy's Merge skips keys that already exist; the edition files may only add keys.
MERGE_OUTPUT=$(cd "$ROOT/Resources" && "$PLIST" -c "Merge $INFO_EDITION" "$CONTENTS/Info.plist" 2>&1)
case "$MERGE_OUTPUT" in *Duplicate*) fail "$INFO_EDITION repeats a key from Info.plist: $MERGE_OUTPUT" ;; esac
[ "$("$PLIST" -c 'Print :CFBundleIdentifier' "$CONTENTS/Info.plist")" = "$BUNDLE_ID" ] \
    || fail "Info.plist bundle identifier is not $BUNDLE_ID"
/usr/bin/plutil -lint -s "$CONTENTS/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$CONTENTS/Resources/AppIcon.icns"
for localization in "$ROOT"/Resources/*.lproj; do
    [ -d "$localization" ] || continue
    ditto "$localization" "$CONTENTS/Resources/$(basename "$localization")"
done
for localization in "$ROOT"/Resources/Localization/*.lproj; do
    [ -d "$localization" ] || continue
    ditto "$localization" "$CONTENTS/Resources/$(basename "$localization")"
done

if [ "$EDITION" = direct ]; then
    HELPER="$CONTENTS/Library/LaunchServices/com.serein.fanfold.helper"
    mkdir -p "$(dirname -- "$HELPER")" "$CONTENTS/Frameworks"
    install_binary SereinFanHelper "$HELPER"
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
fi
# Only libraries embedded above may load through @rpath (the App Store edition: none, so no
# Sparkle); anything else would resolve on this Mac but be missing on customers' Macs.
for library in $(xcrun otool -L "$CONTENTS/MacOS/SereinFan" | awk 'NR > 1 && $1 ~ /^@rpath\// { print $1 }'); do
    case "$EDITION:$library" in
        direct:@rpath/Sparkle.framework/*) ;;
        *) fail "SereinFan loads $library, which this bundle does not embed" ;;
    esac
done

SIGN_ENTITLEMENTS="$WORK/entitlements.plist"
cp "$ROOT/Resources/$ENTITLEMENTS" "$SIGN_ENTITLEMENTS"
if [ -n "${FANFOLD_PROVISIONING_PROFILE:-}" ]; then
    [ -f "$FANFOLD_PROVISIONING_PROFILE" ] || fail "no provisioning profile at $FANFOLD_PROVISIONING_PROFILE"
    /usr/bin/security cms -D -i "$FANFOLD_PROVISIONING_PROFILE" > "$WORK/profile.plist" \
        || fail "cannot decode $FANFOLD_PROVISIONING_PROFILE"
    PROFILE_APP_ID=$("$PLIST" -c 'Print :Entitlements:com.apple.application-identifier' "$WORK/profile.plist") \
        || fail "the profile has no com.apple.application-identifier"
    PROFILE_TEAM=$("$PLIST" -c 'Print :Entitlements:com.apple.developer.team-identifier' "$WORK/profile.plist") \
        || fail "the profile has no com.apple.developer.team-identifier"
    [ "$PROFILE_APP_ID" = "$PROFILE_TEAM.$BUNDLE_ID" ] \
        || fail "the profile is for $PROFILE_APP_ID, not $PROFILE_TEAM.$BUNDLE_ID"
    cp "$FANFOLD_PROVISIONING_PROFILE" "$CONTENTS/embedded.provisionprofile"
    "$PLIST" -c "Add :com.apple.application-identifier string $PROFILE_APP_ID" \
        -c "Add :com.apple.developer.team-identifier string $PROFILE_TEAM" "$SIGN_ENTITLEMENTS"
fi

# Signing identity: FANFOLD_SIGN_IDENTITY if set; otherwise, for the direct edition, the first valid
# "Developer ID Application" identity in the keychains (set FANFOLD_LOCAL_SIGNING=1 to skip it);
# otherwise the optional local self-signed "Fanfold Local Signing" identity (see docs/RELEASING.md),
# so rebuilds keep the same designated requirement and the installed helper keeps accepting the
# app; otherwise ad-hoc ("-").
if [ -z "${FANFOLD_SIGN_IDENTITY:-}" ] && [ "$EDITION" = direct ] && [ -z "${FANFOLD_LOCAL_SIGNING:-}" ]; then
    FANFOLD_SIGN_IDENTITY=$(/usr/bin/security find-identity -v -p codesigning \
        | awk -F'"' '/"Developer ID Application: / { print $2; exit }')
fi
SIGN_IDENTITY=${FANFOLD_SIGN_IDENTITY:-}
LOCAL_KEYCHAIN="$HOME/Library/Keychains/fanfold-dev-signing.keychain-db"
LOCAL_PASSWORD="$HOME/Library/Application Support/Fanfold/dev-signing/keychain-password"
if [ -z "$SIGN_IDENTITY" ] && [ -f "$LOCAL_KEYCHAIN" ] && [ -f "$LOCAL_PASSWORD" ]; then
    /usr/bin/security unlock-keychain -p "$(cat "$LOCAL_PASSWORD")" "$LOCAL_KEYCHAIN" 2>/dev/null \
        || fail "cannot unlock $LOCAL_KEYCHAIN with the saved password. Fix the local signing setup (docs/RELEASING.md, 本地签名) or set FANFOLD_SIGN_IDENTITY=- for an ad-hoc build (the installed helper then asks to be updated)."
    SIGN_IDENTITY=$(/usr/bin/security find-identity -p codesigning "$LOCAL_KEYCHAIN" \
        | awk '/"Fanfold Local Signing"/ { print $2; exit }')
fi
SIGN_IDENTITY=${SIGN_IDENTITY:--}
# Local signatures (FANFOLD_SIGN_IDENTITY unset or "-") have no Team ID and no secure timestamp.
if [ -z "${FANFOLD_SIGN_IDENTITY:-}" ] || [ "$SIGN_IDENTITY" = - ]; then
    LOCAL_SIGNATURE=1
    TIMESTAMP=--timestamp=none
else
    LOCAL_SIGNATURE=
    TIMESTAMP=--timestamp
fi
# Library validation, part of the Hardened Runtime, maps a framework only when its Team ID matches
# the process's. Local signatures have none, so a local direct build could not load Sparkle; only
# those builds turn library validation off. Developer ID builds keep it (one team signs both).
if [ "$EDITION" = direct ] && [ -n "$LOCAL_SIGNATURE" ]; then
    "$PLIST" -c 'Add :com.apple.security.cs.disable-library-validation bool true' "$SIGN_ENTITLEMENTS"
fi

# App Intents metadata and the widget extension go in before the app is signed. The widget script
# signs the extension and extends SIGN_ENTITLEMENTS with what the app needs alongside it: the shared
# app group and, in the App Store edition, the sandbox.
TEAM_ID=${FANFOLD_TEAM_ID:-${PROFILE_TEAM:-}}
if [ -z "$TEAM_ID" ] && [ -z "$LOCAL_SIGNATURE" ]; then
    # Apple certificate names end in "(TEAMID)"; other identities need FANFOLD_TEAM_ID.
    TEAM_ID=$(printf '%s\n' "$SIGN_IDENTITY" | sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p')
fi
# A local direct build without a Team ID shares data with its widget through a development-only
# app group; Team ID and App Store builds never use it.
if [ "$EDITION" = direct ] && [ -n "$LOCAL_SIGNATURE" ] && [ -z "$TEAM_ID" ] \
    && [ -z "${FANFOLD_APP_GROUP_ID:-}" ]; then
    LOCAL_WIDGET_GROUP=${FANFOLD_LOCAL_WIDGET_GROUP:-1}
else
    LOCAL_WIDGET_GROUP=${FANFOLD_LOCAL_WIDGET_GROUP:-0}
fi
EDITION_ARGUMENT=
[ "$EDITION" = direct ] || EDITION_ARGUMENT=appstore
# shellcheck disable=SC2086 # EDITION_ARGUMENT is empty or one word.
FANFOLD_BUILD_CONFIGURATION="$CONFIG" \
    sh "$SCRIPT_DIR/build-intents-metadata.sh" "$STAGE" "$SCRATCH" $EDITION_ARGUMENT
# shellcheck disable=SC2086
FANFOLD_TEAM_ID="$TEAM_ID" FANFOLD_LOCAL_WIDGET_GROUP="$LOCAL_WIDGET_GROUP" \
    FANFOLD_HOST_ENTITLEMENTS="$SIGN_ENTITLEMENTS" FANFOLD_CODESIGN_TIMESTAMP="$TIMESTAMP" \
    sh "$SCRIPT_DIR/build-widget.sh" "$STAGE" "$SIGN_IDENTITY" $EDITION_ARGUMENT
mv "$CONTENTS/Resources/FanfoldWidgetHost.entitlements" "$SIGN_ENTITLEMENTS"

# Every executable gets the Hardened Runtime, which notarization requires. Nested code is signed
# before the bundle that seals it.
sign() {
    /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime "$TIMESTAMP" "$@"
}
if [ "$EDITION" = direct ]; then
    sign --identifier com.serein.fanfold.helper "$HELPER"
    sign "$SPARKLE/Versions/B/Autoupdate"
    sign "$SPARKLE/Versions/B/Updater.app"
    sign "$SPARKLE"
fi
sign --entitlements "$SIGN_ENTITLEMENTS" "$STAGE"
/usr/bin/codesign --verify --deep --strict "$STAGE"
# The App Store edition must not carry the helper, its installer, SMC writes or the updater.
[ "$EDITION" = direct ] || sh "$SCRIPT_DIR/check-appstore-app.sh" "$STAGE"
if [ "$EDITION" = direct ] && [ -z "$LOCAL_SIGNATURE" ] \
    && /usr/bin/codesign -dv "$STAGE" 2>&1 | grep -q '^TeamIdentifier=not set'; then
    fail "$SIGN_IDENTITY has no Team ID, so library validation would refuse Sparkle at launch. Use a Developer ID identity, or leave FANFOLD_SIGN_IDENTITY unset for a local build."
fi

rm -rf "$APP" "$ROOT/.build/$APP_NAME.dSYMs"
mv "$STAGE" "$APP"
[ "$CONFIG" != release ] || mv "$WORK/dSYMs" "$ROOT/.build/$APP_NAME.dSYMs"
printf '%s\n' "$APP"
