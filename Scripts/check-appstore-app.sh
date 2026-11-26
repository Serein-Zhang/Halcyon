#!/bin/sh
# Checks a built App Store edition: no helper, installer, SMC write, updater or licence code in any
# of its executables, even unreachable; none of the direct edition's embedded parts; every bundle
# sandboxed. Scripts/build-app.sh runs it on each App Store build before moving the app into place.
#
#   sh Scripts/check-appstore-app.sh <path to Fanfold-AppStore.app>
set -eu

fail() {
    printf 'check-appstore-app: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 1 ] || { printf 'Usage: sh Scripts/check-appstore-app.sh <app-path>\n' >&2; exit 2; }
APP=$1
PLIST=/usr/libexec/PlistBuddy
INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || fail "not an app bundle: $APP"
[ "$("$PLIST" -c 'Print :CFBundleIdentifier' "$INFO")" = com.serein.fanfold.appstore ] \
    || fail "$APP is not the App Store edition"

# The direct edition embeds the helper (Contents/Library) and Sparkle (Contents/Frameworks).
[ ! -e "$APP/Contents/Library" ] || fail "the bundle contains Contents/Library"
[ ! -e "$APP/Contents/Frameworks" ] || fail "the bundle contains Contents/Frameworks"
for key in SUFeedURL SUPublicEDKey; do
    if "$PLIST" -c "Print :$key" "$INFO" >/dev/null 2>&1; then fail "Info.plist has the Sparkle key $key"; fi
done

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fanfold-appstore-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

# check_bundle <bundle>: the app or one of its extensions.
check_bundle() {
    name=$(basename -- "$1")
    executable="$1/Contents/MacOS/$("$PLIST" -c 'Print :CFBundleExecutable' "$1/Contents/Info.plist")"
    [ -f "$executable" ] || fail "$name has no executable"
    # Strings and symbol names: the helper's install arguments and label, the authorization and
    # SMC-write entry points, Sparkle's updater class and the licence prefix.
    xcrun strings -a "$executable" > "$WORK/strings.txt"
    for marker in --install-helper --uninstall-helper com.serein.fanfold.helper \
        AuthorizationExecuteWithPrivileges CSMCLaunchPrivileged CSMCWrite SPUUpdater FANFOLD1-; do
        if grep -qF -- "$marker" "$WORK/strings.txt"; then
            fail "$name still contains '$marker'; guard that code with #if !APP_STORE"
        fi
    done
    if xcrun otool -L "$executable" | grep -q Sparkle; then fail "$name links Sparkle"; fi
    /usr/bin/codesign -d --entitlements - --xml "$1" > "$WORK/entitlements.plist" 2>/dev/null \
        || fail "$name is not signed"
    [ "$("$PLIST" -c 'Print :com.apple.security.app-sandbox' "$WORK/entitlements.plist" 2>/dev/null)" = true ] \
        || fail "$name is not sandboxed"
}
check_bundle "$APP"
for plugin in "$APP"/Contents/PlugIns/*.appex; do
    if [ -d "$plugin" ]; then check_bundle "$plugin"; fi
done
printf 'App Store checks passed: %s\n' "$APP"
