#!/bin/sh
# Mac App Store package: builds the sandboxed edition with the distribution identity and profiles,
# which also checks that no helper, installer or updater code made it in
# (Scripts/check-appstore-app.sh), and wraps the app in a signed installer package for App Store
# Connect. Uploading is a separate step (docs/RELEASING.md).
#
#   FANFOLD_APPSTORE_IDENTITY="Apple Distribution: <Name> (<TEAMID>)" \
#   FANFOLD_APPSTORE_INSTALLER_IDENTITY="3rd Party Mac Developer Installer: <Name> (<TEAMID>)" \
#   FANFOLD_APPSTORE_PROFILE=/path/to/<Mac App Store profile>.provisionprofile \
#   FANFOLD_APPSTORE_WIDGET_PROFILE=/path/to/<widget's Mac App Store profile>.provisionprofile \
#   sh Scripts/package-appstore.sh
#
# Optional: FANFOLD_ARCHS (default "arm64 x86_64").
# Output: dist/<version>/Fanfold-AppStore-<version>.pkg and Fanfold-AppStore-<version>-dSYMs.zip
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
PLIST=/usr/libexec/PlistBuddy

fail() {
    printf 'package-appstore: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 0 ] || fail "takes no arguments; configure it with the environment variables in its header"

APP_IDENTITY=${FANFOLD_APPSTORE_IDENTITY:-}
INSTALLER_IDENTITY=${FANFOLD_APPSTORE_INSTALLER_IDENTITY:-}
PROFILE=${FANFOLD_APPSTORE_PROFILE:-}
case "$APP_IDENTITY" in
    "Apple Distribution: "*|"3rd Party Mac Developer Application: "*) ;;
    "") fail "set FANFOLD_APPSTORE_IDENTITY to an 'Apple Distribution: …' identity" ;;
    *) fail "FANFOLD_APPSTORE_IDENTITY is not an App Store distribution identity: $APP_IDENTITY" ;;
esac
case "$INSTALLER_IDENTITY" in
    "3rd Party Mac Developer Installer: "*|"Mac Installer Distribution: "*) ;;
    "") fail "set FANFOLD_APPSTORE_INSTALLER_IDENTITY to a '3rd Party Mac Developer Installer: …' identity" ;;
    *) fail "FANFOLD_APPSTORE_INSTALLER_IDENTITY is not an installer identity: $INSTALLER_IDENTITY" ;;
esac
/usr/bin/security find-identity -v -p codesigning | grep -qF "\"$APP_IDENTITY\"" \
    || fail "no valid '$APP_IDENTITY' certificate with its private key in the keychain"
/usr/bin/security find-identity -v | grep -qF "\"$INSTALLER_IDENTITY\"" \
    || fail "no valid '$INSTALLER_IDENTITY' certificate with its private key in the keychain"
[ -n "$PROFILE" ] || fail "set FANFOLD_APPSTORE_PROFILE to the Mac App Store provisioning profile"
WIDGET_PROFILE=${FANFOLD_APPSTORE_WIDGET_PROFILE:-}
[ -n "$WIDGET_PROFILE" ] \
    || fail "set FANFOLD_APPSTORE_WIDGET_PROFILE to the Mac App Store provisioning profile of com.serein.fanfold.appstore.widget"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fanfold-appstore.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
for profile in "$PROFILE" "$WIDGET_PROFILE"; do
    [ -f "$profile" ] || fail "no provisioning profile at $profile"
    /usr/bin/security cms -D -i "$profile" > "$WORK/profile.plist" || fail "cannot decode $profile"
    if "$PLIST" -c 'Print :ProvisionedDevices' "$WORK/profile.plist" >/dev/null 2>&1; then
        fail "$profile is a development profile; App Store Connect needs a Mac App Store distribution profile"
    fi
done

VERSION=$("$PLIST" -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")
BUILD=$("$PLIST" -c 'Print :CFBundleVersion' "$ROOT/Resources/Info.plist")
OUT="$ROOT/dist/$VERSION"
PKG="$OUT/Fanfold-AppStore-$VERSION.pkg"
[ ! -e "$PKG" ] || fail "$PKG already exists; bump the version in Resources/Info.plist or move the old package"

# build-app.sh embeds the profiles, adds their application and team identifiers to the
# entitlements before signing, names the widget's app group after the profile's team, and runs
# Scripts/check-appstore-app.sh on the signed app.
FANFOLD_SIGN_IDENTITY="$APP_IDENTITY" FANFOLD_PROVISIONING_PROFILE="$PROFILE" \
    FANFOLD_WIDGET_PROVISIONING_PROFILE="$WIDGET_PROFILE" \
    FANFOLD_ARCHS="${FANFOLD_ARCHS:-arm64 x86_64}" sh "$ROOT/Scripts/build-app.sh" release appstore
APP="$ROOT/.build/Fanfold-AppStore.app"
WIDGET="$APP/Contents/PlugIns/FanfoldWidget.appex"

if xcrun strings -a "$APP/Contents/MacOS/SereinFan" | grep -qF IOHIDEventSystemClientCreate; then
    printf 'package-appstore: note: temperatures use the private IOHIDEventSystemClient API (App Review 2.5.1 risk; docs/RELEASING.md)\n' >&2
fi

/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
for bundle in "$APP" "$WIDGET"; do
    /usr/bin/codesign -d --entitlements - --xml "$bundle" > "$WORK/entitlements.plist" 2>/dev/null
    "$PLIST" -c 'Print :com.apple.application-identifier' "$WORK/entitlements.plist" >/dev/null \
        || fail "the signature of $(basename "$bundle") lacks its profile's application identifier"
    [ -f "$bundle/Contents/embedded.provisionprofile" ] \
        || fail "the provisioning profile was not embedded in $(basename "$bundle")"
done

mkdir -p "$OUT"
productbuild --component "$APP" /Applications --sign "$INSTALLER_IDENTITY" --timestamp "$PKG"
pkgutil --check-signature "$PKG"
# The binary is stripped; these symbolicate crash reports by hand.
ditto -c -k --keepParent "$ROOT/.build/Fanfold-AppStore.dSYMs" "$OUT/Fanfold-AppStore-$VERSION-dSYMs.zip"

printf '\nApp Store package %s (build %s): %s\n' "$VERSION" "$BUILD" "$PKG"
printf 'Upload it to App Store Connect with Apple'\''s Transporter app (docs/RELEASING.md).\n'
