#!/bin/sh
# Builds, embeds and signs the WidgetKit extension (Contents/PlugIns/HalcyonWidget.appex) and writes
# the entitlements the host app must be signed with to Contents/Resources/HalcyonWidgetHost.entitlements.
# Scripts/build/build-app.sh runs it before signing the app and moves that file out of the bundle.
#
# Environment (all optional):
#   HALCYON_ARCHS                      as in build-app.sh; several make a universal extension.
#   HALCYON_TEAM_ID                    signing team; the app group becomes <TEAMID>.com.serein.halcyon.
#   HALCYON_APP_GROUP_ID               a different app group (Team ID prefix, or a provisioned group.*).
#   HALCYON_LOCAL_WIDGET_GROUP=1       local signing only: a development app group.
#   HALCYON_WIDGET_PROVISIONING_PROFILE embedded in the extension; its App ID must be <host id>.widget.
#   HALCYON_HOST_ENTITLEMENTS          the host's own entitlements, extended rather than replaced.
#   HALCYON_CODESIGN_TIMESTAMP         --timestamp or --timestamp=none (default: none for ad-hoc "-").
set -eu

if [ "$#" -ne 2 ]; then
    echo "Usage: sh Scripts/build/build-widget.sh <app-path> <sign-identity>" >&2
    exit 2
fi
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
APP=$1
IDENTITY=$2
[ -f "$APP/Contents/Info.plist" ] || { echo "Not an app bundle: $APP" >&2; exit 1; }
APP=$(CDPATH= cd -- "$APP" && pwd)
SDK=$(xcrun --sdk macosx --show-sdk-path)
ARCHS=${HALCYON_ARCHS:-$(uname -m)}
for arch in $ARCHS; do
    case "$arch" in arm64|x86_64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1;; esac
done
PLIST=/usr/libexec/PlistBuddy
HOST_INFO="$APP/Contents/Info.plist"
HOST_ID=$($PLIST -c 'Print :CFBundleIdentifier' "$HOST_INFO")
[ "$HOST_ID" = com.serein.halcyon ] \
    || { echo "Unexpected host bundle identifier: $HOST_ID" >&2; exit 1; }

# A TEAMID-prefixed macOS group needs no provisioning profile, but its prefix must match
# the actual signing team. A group.* identifier requires provisioning for distribution.
# The opt-in local group was tested with two ad-hoc sandboxed processes. It is
# for development, not a substitute for provisioned or Team ID based release signing.
TEAM=${HALCYON_TEAM_ID:-}
GROUP=${HALCYON_APP_GROUP_ID:-}
LOCAL_GROUP=${HALCYON_LOCAL_WIDGET_GROUP:-0}
case "$LOCAL_GROUP" in
    0) ;;
    1)
        [ -z "$TEAM" ] && [ -z "$GROUP" ] || {
            echo "Local app group is only for development without a Team ID or custom group" >&2; exit 1; }
        GROUP=group.com.serein.halcyon.localdev
        echo "Warning: local ad-hoc app group is for development only, not distribution." >&2 ;;
    *) echo "HALCYON_LOCAL_WIDGET_GROUP must be 0 or 1" >&2; exit 1 ;;
esac
if [ -n "$TEAM" ]; then
    case "$TEAM" in *[!A-Za-z0-9]*|'') echo "Invalid HALCYON_TEAM_ID" >&2; exit 1;; esac
    [ ${#TEAM} -eq 10 ] || { echo "HALCYON_TEAM_ID must contain 10 characters" >&2; exit 1; }
    GROUP=${GROUP:-$TEAM.com.serein.halcyon}
fi
if [ -n "$GROUP" ]; then
    case "$GROUP" in
        "$TEAM".*) [ -n "$TEAM" ] || { echo "A Team ID is required" >&2; exit 1; } ;;
        group.*) [ "$LOCAL_GROUP" = 1 ] || [ -n "${HALCYON_WIDGET_PROVISIONING_PROFILE:-}" ] || {
            echo "group.* requires HALCYON_WIDGET_PROVISIONING_PROFILE and a matching host profile" >&2; exit 1; } ;;
        *) echo "App group must use the signing Team ID prefix or a provisioned group.* identifier" >&2; exit 1;;
    esac
else
    echo "Warning: no app group configured; widget installs but shows no live data. Set HALCYON_TEAM_ID for signed distribution." >&2
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-widget.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
PLUGIN="$APP/Contents/PlugIns/HalcyonWidget.appex"
mkdir -p "$PLUGIN/Contents/MacOS" "$PLUGIN/Contents/Resources" "$APP/Contents/Resources"
INFO="$PLUGIN/Contents/Info.plist"
cp "$ROOT/Resources/Widget/Info.plist" "$INFO"
$PLIST -c "Set :CFBundleIdentifier $HOST_ID.widget" "$INFO"
for key in CFBundleVersion CFBundleShortVersionString; do
    value=$($PLIST -c "Print :$key" "$HOST_INFO")
    $PLIST -c "Set :$key $value" "$INFO"
done
$PLIST -c "Delete :HalcyonAppGroupIdentifier" "$HOST_INFO" 2>/dev/null || true
cp "$ROOT/Resources/Widget/Widget.entitlements" "$WORK/widget.entitlements"
HOST_ENTITLEMENTS="$APP/Contents/Resources/HalcyonWidgetHost.entitlements"
if [ -n "${HALCYON_HOST_ENTITLEMENTS:-}" ]; then
    cp "$HALCYON_HOST_ENTITLEMENTS" "$HOST_ENTITLEMENTS"
else
    /usr/bin/plutil -create xml1 "$HOST_ENTITLEMENTS"
fi
if [ -n "$GROUP" ]; then
    $PLIST -c "Add :HalcyonAppGroupIdentifier string $GROUP" "$HOST_INFO"
    $PLIST -c "Add :HalcyonAppGroupIdentifier string $GROUP" "$INFO"
    for entitlements in "$WORK/widget.entitlements" "$HOST_ENTITLEMENTS"; do
        if ! $PLIST -c 'Print :com.apple.security.application-groups' "$entitlements" >/dev/null 2>&1; then
            $PLIST -c 'Add :com.apple.security.application-groups array' "$entitlements"
        fi
        $PLIST -c "Add :com.apple.security.application-groups:0 string $GROUP" "$entitlements"
    done
fi
if [ -n "${HALCYON_WIDGET_PROVISIONING_PROFILE:-}" ]; then
    PROFILE=$HALCYON_WIDGET_PROVISIONING_PROFILE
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
    # The widget signature must name the profile's App ID and team.
    $PLIST -c "Add :com.apple.application-identifier string $PROFILE_APP_ID" \
        -c "Add :com.apple.developer.team-identifier string $PROFILE_TEAM" "$WORK/widget.entitlements"
fi
for localization in "$ROOT"/Resources/Widget/*.lproj; do
    [ -d "$localization" ] || continue
    cp -R "$localization" "$PLUGIN/Contents/Resources/"
done
for arch in $ARCHS; do
    xcrun swiftc -swift-version 6 -O -parse-as-library -application-extension \
        -sdk "$SDK" -target "$arch-apple-macosx14.0" -D HALCYON_WIDGET \
        -module-name HalcyonWidget "$ROOT/Sources/HalcyonApp/Integrations/Widget/WidgetBridge.swift" \
        "$ROOT/Sources/HalcyonWidget/HalcyonWidget.swift" -o "$WORK/HalcyonWidget-$arch"
done
set -- "$WORK"/HalcyonWidget-*
if [ "$#" -eq 1 ]; then
    mv "$1" "$PLUGIN/Contents/MacOS/HalcyonWidget"
else
    xcrun lipo -create "$@" -output "$PLUGIN/Contents/MacOS/HalcyonWidget"
fi
# The Hardened Runtime, which notarization requires of every executable.
case "$IDENTITY" in -) TIMESTAMP=--timestamp=none ;; *) TIMESTAMP=--timestamp ;; esac
/usr/bin/codesign --force --sign "$IDENTITY" --options runtime "${HALCYON_CODESIGN_TIMESTAMP:-$TIMESTAMP}" \
    --entitlements "$WORK/widget.entitlements" "$PLUGIN"
/usr/bin/codesign --verify --strict "$PLUGIN"
printf 'Widget: %s\nHost entitlements (use when signing the app): %s\n' "$PLUGIN" "$HOST_ENTITLEMENTS"
