#!/bin/sh
# Builds, embeds and signs the WidgetKit extension (Contents/PlugIns/FanfoldWidget.appex) and writes
# the entitlements the host app must be signed with to Contents/Resources/FanfoldWidgetHost.entitlements.
# Scripts/build-app.sh runs it before signing the app and moves that file out of the bundle.
#
# Environment (all optional):
#   FANFOLD_ARCHS                      as in build-app.sh; several make a universal extension.
#   FANFOLD_TEAM_ID                    signing team; the app group becomes <TEAMID>.com.serein.fanfold.
#   FANFOLD_APP_GROUP_ID               a different app group (Team ID prefix, or a provisioned group.*).
#   FANFOLD_LOCAL_WIDGET_GROUP=1       direct edition, local signing only: a development app group.
#   FANFOLD_WIDGET_PROVISIONING_PROFILE embedded in the extension; its App ID must be <host id>.widget.
#   FANFOLD_HOST_ENTITLEMENTS          the host's own entitlements, extended rather than replaced.
#   FANFOLD_CODESIGN_TIMESTAMP         --timestamp or --timestamp=none (default: none for ad-hoc "-").
set -eu

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ] || { [ "$#" -eq 3 ] && [ "$3" != appstore ]; }; then
    echo "Usage: sh Scripts/build-widget.sh <app-path> <sign-identity> [appstore]" >&2
    exit 2
fi
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
APP=$1
IDENTITY=$2
EDITION=${3:-direct}
[ -f "$APP/Contents/Info.plist" ] || { echo "Not an app bundle: $APP" >&2; exit 1; }
APP=$(CDPATH= cd -- "$APP" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
ARCHS=${FANFOLD_ARCHS:-$(uname -m)}
for arch in $ARCHS; do
    case "$arch" in arm64|x86_64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1;; esac
done
PLIST=/usr/libexec/PlistBuddy
HOST_INFO="$APP/Contents/Info.plist"
HOST_ID=$($PLIST -c 'Print :CFBundleIdentifier' "$HOST_INFO")
case "$EDITION:$HOST_ID" in
    direct:com.serein.fanfold|appstore:com.serein.fanfold.appstore) ;;
    *) echo "Bundle identifier $HOST_ID does not match edition $EDITION" >&2; exit 1;;
esac

# A TEAMID-prefixed macOS group needs no provisioning profile, but its prefix must match
# the actual signing team. A group.* identifier requires provisioning for distribution.
# The opt-in, direct-only local group was tested with two ad-hoc sandboxed processes. It is
# for development, not a substitute for provisioned or Team ID based release signing.
TEAM=${FANFOLD_TEAM_ID:-}
GROUP=${FANFOLD_APP_GROUP_ID:-}
LOCAL_GROUP=${FANFOLD_LOCAL_WIDGET_GROUP:-0}
case "$LOCAL_GROUP" in
    0) ;;
    1)
        [ "$EDITION" = direct ] && [ -z "$TEAM" ] && [ -z "$GROUP" ] || {
            echo "Local app group is only for direct development without a Team ID or custom group" >&2; exit 1; }
        GROUP=group.com.serein.fanfold.localdev
        echo "Warning: local ad-hoc app group is for development only, not distribution." >&2 ;;
    *) echo "FANFOLD_LOCAL_WIDGET_GROUP must be 0 or 1" >&2; exit 1 ;;
esac
if [ -n "$TEAM" ]; then
    case "$TEAM" in *[!A-Za-z0-9]*|'') echo "Invalid FANFOLD_TEAM_ID" >&2; exit 1;; esac
    [ ${#TEAM} -eq 10 ] || { echo "FANFOLD_TEAM_ID must contain 10 characters" >&2; exit 1; }
    GROUP=${GROUP:-$TEAM.com.serein.fanfold}
fi
if [ -n "$GROUP" ]; then
    case "$GROUP" in
        "$TEAM".*) [ -n "$TEAM" ] || { echo "A Team ID is required" >&2; exit 1; } ;;
        group.*) [ "$LOCAL_GROUP" = 1 ] || [ -n "${FANFOLD_WIDGET_PROVISIONING_PROFILE:-}" ] || {
            echo "group.* requires FANFOLD_WIDGET_PROVISIONING_PROFILE and a matching host profile" >&2; exit 1; } ;;
        *) echo "App group must use the signing Team ID prefix or a provisioned group.* identifier" >&2; exit 1;;
    esac
else
    echo "Warning: no app group configured; widget installs but shows no live data. Set FANFOLD_TEAM_ID for signed distribution." >&2
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fanfold-widget.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
PLUGIN="$APP/Contents/PlugIns/FanfoldWidget.appex"
mkdir -p "$PLUGIN/Contents/MacOS" "$PLUGIN/Contents/Resources" "$APP/Contents/Resources"
INFO="$PLUGIN/Contents/Info.plist"
cp "$ROOT/Resources/Widget/Info.plist" "$INFO"
$PLIST -c "Set :CFBundleIdentifier $HOST_ID.widget" "$INFO"
for key in CFBundleVersion CFBundleShortVersionString; do
    value=$($PLIST -c "Print :$key" "$HOST_INFO")
    $PLIST -c "Set :$key $value" "$INFO"
done
$PLIST -c "Delete :FanfoldAppGroupIdentifier" "$HOST_INFO" 2>/dev/null || true
cp "$ROOT/Resources/Widget/Widget.entitlements" "$WORK/widget.entitlements"
HOST_ENTITLEMENTS="$APP/Contents/Resources/FanfoldWidgetHost.entitlements"
if [ -n "${FANFOLD_HOST_ENTITLEMENTS:-}" ]; then
    cp "$FANFOLD_HOST_ENTITLEMENTS" "$HOST_ENTITLEMENTS"
else
    /usr/bin/plutil -create xml1 "$HOST_ENTITLEMENTS"
fi
if [ "$EDITION" = appstore ]; then
    $PLIST -c 'Delete :com.apple.security.app-sandbox' "$HOST_ENTITLEMENTS" 2>/dev/null || true
    $PLIST -c 'Add :com.apple.security.app-sandbox bool true' "$HOST_ENTITLEMENTS"
fi
if [ -n "$GROUP" ]; then
    $PLIST -c "Add :FanfoldAppGroupIdentifier string $GROUP" "$HOST_INFO"
    $PLIST -c "Add :FanfoldAppGroupIdentifier string $GROUP" "$INFO"
    for entitlements in "$WORK/widget.entitlements" "$HOST_ENTITLEMENTS"; do
        if ! $PLIST -c 'Print :com.apple.security.application-groups' "$entitlements" >/dev/null 2>&1; then
            $PLIST -c 'Add :com.apple.security.application-groups array' "$entitlements"
        fi
        $PLIST -c "Add :com.apple.security.application-groups:0 string $GROUP" "$entitlements"
    done
fi
if [ -n "${FANFOLD_WIDGET_PROVISIONING_PROFILE:-}" ]; then
    PROFILE=$FANFOLD_WIDGET_PROVISIONING_PROFILE
    [ -f "$PROFILE" ] || { echo "No widget provisioning profile at $PROFILE" >&2; exit 1; }
    /usr/bin/security cms -D -i "$PROFILE" > "$WORK/profile.plist" || { echo "Cannot decode $PROFILE" >&2; exit 1; }
    PROFILE_APP_ID=$($PLIST -c 'Print :Entitlements:com.apple.application-identifier' "$WORK/profile.plist") \
        || { echo "$PROFILE has no com.apple.application-identifier" >&2; exit 1; }
    PROFILE_TEAM=$($PLIST -c 'Print :Entitlements:com.apple.developer.team-identifier' "$WORK/profile.plist") \
        || { echo "$PROFILE has no com.apple.developer.team-identifier" >&2; exit 1; }
    [ "$PROFILE_APP_ID" = "$PROFILE_TEAM.$HOST_ID.widget" ] \
        || { echo "The widget profile is for $PROFILE_APP_ID, not $PROFILE_TEAM.$HOST_ID.widget" >&2; exit 1; }
    [ -z "$TEAM" ] || [ "$TEAM" = "$PROFILE_TEAM" ] \
        || { echo "The widget profile belongs to team $PROFILE_TEAM, not $TEAM" >&2; exit 1; }
    cp "$PROFILE" "$PLUGIN/Contents/embedded.provisionprofile"
    # As for the host (build-app.sh): the signature must name the profile's App ID and team.
    $PLIST -c "Add :com.apple.application-identifier string $PROFILE_APP_ID" \
        -c "Add :com.apple.developer.team-identifier string $PROFILE_TEAM" "$WORK/widget.entitlements"
fi
for localization in "$ROOT"/Resources/Widget/*.lproj; do
    [ -d "$localization" ] || continue
    cp -R "$localization" "$PLUGIN/Contents/Resources/"
done
for arch in $ARCHS; do
    xcrun swiftc -swift-version 6 -O -parse-as-library -application-extension \
        -sdk "$SDK" -target "$arch-apple-macosx14.0" -D FANFOLD_WIDGET \
        -module-name FanfoldWidget "$ROOT/Sources/SereinFan/WidgetBridge.swift" \
        "$ROOT/Sources/FanfoldWidget/FanfoldWidget.swift" -o "$WORK/FanfoldWidget-$arch"
done
set -- "$WORK"/FanfoldWidget-*
if [ "$#" -eq 1 ]; then
    mv "$1" "$PLUGIN/Contents/MacOS/FanfoldWidget"
else
    xcrun lipo -create "$@" -output "$PLUGIN/Contents/MacOS/FanfoldWidget"
fi
# The Hardened Runtime, which notarization requires of every executable.
case "$IDENTITY" in -) TIMESTAMP=--timestamp=none ;; *) TIMESTAMP=--timestamp ;; esac
/usr/bin/codesign --force --sign "$IDENTITY" --options runtime "${FANFOLD_CODESIGN_TIMESTAMP:-$TIMESTAMP}" \
    --entitlements "$WORK/widget.entitlements" "$PLUGIN"
/usr/bin/codesign --verify --strict "$PLUGIN"
printf 'Widget: %s\nHost entitlements (use when signing the app): %s\n' "$PLUGIN" "$HOST_ENTITLEMENTS"
