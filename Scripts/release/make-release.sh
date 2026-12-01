#!/bin/sh
# Website release: Developer ID signing → notarization → stapling → zip and dmg → Sparkle
# appcast. Publishing the files is a separate, deliberate step printed at the end.
#
#   HALCYON_UPDATE_CHANNEL=stable|beta
#   HALCYON_UPDATE_FEED_URL=https://<persistent-index>/appcast.xml
#   HALCYON_UPDATE_DOWNLOAD_URL_PREFIX=https://<actual-download-location>/<version>/
#   HALCYON_UPDATE_APPCAST_SEED=/path/to/trusted-local-appcast.xml
#   HALCYON_NOTARY_PROFILE=<keychain profile>, or all three:
#   HALCYON_NOTARY_KEY_PATH, HALCYON_NOTARY_KEY_ID, HALCYON_NOTARY_ISSUER_ID
#   sh Scripts/release/make-release.sh
#
# For a new index, use HALCYON_UPDATE_INITIALIZE_APPCAST=1 instead of a seed. The release script
# never fetches or publishes the feed. One-time setup: docs/release/RELEASING.md.
# Output in dist/<version>-build<build>/: Halcyon-<version>.dmg, Halcyon-<version>-dSYMs.zip (keep, do not
# publish) and updates/{Halcyon-<version>.zip,appcast.xml}.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
PLIST=/usr/libexec/PlistBuddy
UPDATE_CONFIG="$ROOT/Scripts/build/update-config.py"
REPOSITORY=Serein-Zhang/Halcyon
ACCOUNT=${HALCYON_SPARKLE_ACCOUNT:-fanfold}

fail() {
    printf 'make-release: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 0 ] || fail "takes no arguments; configure it with the environment variables in its header"

# Fail closed before signing credentials, builds, or uploads are touched.
python3 "$UPDATE_CONFIG" validate-release || fail "invalid Sparkle update configuration"
CHANNEL=$HALCYON_UPDATE_CHANNEL
FEED_URL=$HALCYON_UPDATE_FEED_URL
DOWNLOAD_PREFIX=$HALCYON_UPDATE_DOWNLOAD_URL_PREFIX

# Preconditions, all checked before anything is built or uploaded to Apple.
IDENTITY=${HALCYON_DEVELOPER_ID:-}
NOTARY_PROFILE=${HALCYON_NOTARY_PROFILE:-}
NOTARY_KEY_PATH=${HALCYON_NOTARY_KEY_PATH:-}
NOTARY_KEY_ID=${HALCYON_NOTARY_KEY_ID:-}
NOTARY_ISSUER_ID=${HALCYON_NOTARY_ISSUER_ID:-}
if [ -n "$NOTARY_PROFILE" ]; then
    [ -z "$NOTARY_KEY_PATH$NOTARY_KEY_ID$NOTARY_ISSUER_ID" ] \
        || fail "choose either HALCYON_NOTARY_PROFILE or the three notary API settings, not both"
else
    [ -n "$NOTARY_KEY_PATH" ] && [ -r "$NOTARY_KEY_PATH" ] && [ -n "$NOTARY_KEY_ID" ] && [ -n "$NOTARY_ISSUER_ID" ] \
        || fail "set HALCYON_NOTARY_PROFILE or all three HALCYON_NOTARY_KEY_PATH/KEY_ID/ISSUER_ID settings"
fi
notarytool() {
    if [ -n "$NOTARY_PROFILE" ]; then
        xcrun notarytool "$@" --keychain-profile "$NOTARY_PROFILE"
    else
        xcrun notarytool "$@" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
    fi
}
case "$IDENTITY" in
    "Developer ID Application: "*" ("??????????")") ;;
    "") fail "set HALCYON_DEVELOPER_ID to the full name of a Developer ID Application identity" ;;
    *) fail "HALCYON_DEVELOPER_ID is not a 'Developer ID Application: <Name> (<TEAMID>)' identity: $IDENTITY" ;;
esac
/usr/bin/security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\"" \
    || fail "no valid '$IDENTITY' certificate with its private key in the keychain"
notarytool history --output-format json >/dev/null || fail "notarytool could not authenticate"
if [ -z "${HALCYON_ALLOW_DIRTY:-}" ] && [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
    fail "the working tree has uncommitted changes; commit them or set HALCYON_ALLOW_DIRTY=1"
fi

swift package --package-path "$ROOT" resolve
SPARKLE_BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"
[ -x "$SPARKLE_BIN/generate_appcast" ] || fail "Sparkle tools missing at $SPARKLE_BIN"
FEED_KEY=$("$PLIST" -c 'Print :SUPublicEDKey' "$ROOT/Resources/App/Info.plist")
KEYCHAIN_KEY=$("$SPARKLE_BIN/generate_keys" --account "$ACCOUNT" -p) \
    || fail "no Sparkle EdDSA key for account '$ACCOUNT' in the login keychain"
[ "$KEYCHAIN_KEY" = "$FEED_KEY" ] \
    || fail "the keychain's Sparkle key ($KEYCHAIN_KEY) does not match SUPublicEDKey in Info.plist ($FEED_KEY)"

VERSION=$("$PLIST" -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/App/Info.plist")
BUILD=$("$PLIST" -c 'Print :CFBundleVersion' "$ROOT/Resources/App/Info.plist")
OUT="$ROOT/dist/$VERSION-build$BUILD"
[ ! -e "$OUT" ] || fail "$OUT already exists; use a new build number or move the old output"
TAG="v$VERSION"

HALCYON_SIGN_IDENTITY="$IDENTITY" HALCYON_ARCHS="${HALCYON_ARCHS:-arm64 x86_64}" \
    HALCYON_UPDATE_FEED_URL="$FEED_URL" HALCYON_UPDATE_CHANNEL="$CHANNEL" \
    HALCYON_UPDATE_DOWNLOAD_URL_PREFIX="$DOWNLOAD_PREFIX" \
    sh "$ROOT/Scripts/build/build-app.sh" release

WORK=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
APP="$WORK/Halcyon.app"
ditto "$ROOT/.build/Halcyon.app" "$APP"
BUNDLE_FEED_URL=$("$PLIST" -c 'Print :SUFeedURL' "$APP/Contents/Info.plist" 2>/dev/null) \
    || fail "the signed app bundle has no SUFeedURL"
BUNDLE_CHANNEL=$("$PLIST" -c 'Print :HalcyonUpdateChannel' "$APP/Contents/Info.plist" 2>/dev/null) \
    || fail "the signed app bundle has no HalcyonUpdateChannel"
[ "$BUNDLE_FEED_URL" = "$FEED_URL" ] || fail "the signed app's SUFeedURL differs from HALCYON_UPDATE_FEED_URL"
[ "$BUNDLE_CHANNEL" = "$CHANNEL" ] || fail "the signed app's HalcyonUpdateChannel differs from HALCYON_UPDATE_CHANNEL"

# The signature must be a timestamped Developer ID one with the Hardened Runtime and none of the
# exceptions local builds use.
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/codesign -dvv "$APP" > "$WORK/signature.txt" 2>&1
grep -q "^Authority=$IDENTITY\$" "$WORK/signature.txt" || fail "the app is not signed by $IDENTITY"
grep -q '^Timestamp=' "$WORK/signature.txt" || fail "the signature has no secure timestamp"
grep -q 'flags=.*runtime' "$WORK/signature.txt" || fail "the Hardened Runtime is off"
/usr/bin/codesign -d --entitlements - --xml "$APP" > "$WORK/entitlements.plist" 2>/dev/null
for key in com.apple.security.cs.disable-library-validation com.apple.security.get-task-allow; do
    if "$PLIST" -c "Print :$key" "$WORK/entitlements.plist" >/dev/null 2>&1; then
        fail "release entitlements must not contain $key"
    fi
done

# notarize <file>: submits, waits, and fails with Apple's log unless the result is Accepted.
notarize() {
    notarytool submit "$1" --wait --output-format json > "$WORK/notary.json" || true
    status=$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || echo unknown)
    if [ "$status" != Accepted ]; then
        if id=$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null); then
            notarytool log "$id" >&2 || true
        else
            cat "$WORK/notary.json" >&2
        fi
        fail "notarization of $(basename -- "$1") ended with status: $status"
    fi
}

ditto -c -k --keepParent "$APP" "$WORK/Halcyon-notarize.zip"
notarize "$WORK/Halcyon-notarize.zip"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"

mkdir -p "$OUT/updates"
# Sparkle installs from this archive; it is made after stapling so the ticket travels with it.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/updates/Halcyon-$VERSION.zip"

# The shipped binaries are stripped; keep the matching dSYMs to symbolicate crash reports.
uuids() { xcrun dwarfdump --uuid "$1" | awk '{ print $2, $3 }' | sort; }
DSYMS="$ROOT/.build/Halcyon.dSYMs"
[ "$(uuids "$APP/Contents/MacOS/Halcyon")" = "$(uuids "$DSYMS/Halcyon.dSYM")" ] \
    || fail "the Halcyon dSYM does not match the app"
ditto -c -k --keepParent "$DSYMS" "$OUT/Halcyon-$VERSION-dSYMs.zip"

DMG="$OUT/Halcyon-$VERSION.dmg"
sh "$SCRIPT_DIR/build-dmg.sh" "$APP" "$DMG" "Halcyon $VERSION"
/usr/bin/codesign --sign "$IDENTITY" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

# Seed only from the operator-supplied trusted local copy. The generator updates that feed and keeps
# the other Sparkle channel; --maximum-versions 0 preserves all existing feed history.
if [ -n "${HALCYON_UPDATE_APPCAST_SEED:-}" ]; then
    cp "$HALCYON_UPDATE_APPCAST_SEED" "$OUT/updates/appcast.xml"
fi
if [ "$CHANNEL" = beta ]; then
    "$SPARKLE_BIN/generate_appcast" --account "$ACCOUNT" \
        --download-url-prefix "$DOWNLOAD_PREFIX" --maximum-versions 0 --maximum-deltas 0 \
        --channel beta "$OUT/updates"
else
    "$SPARKLE_BIN/generate_appcast" --account "$ACCOUNT" \
        --download-url-prefix "$DOWNLOAD_PREFIX" --maximum-versions 0 --maximum-deltas 0 \
        "$OUT/updates"
fi
grep -q 'sparkle:edSignature=' "$OUT/updates/appcast.xml" || fail "the appcast has no EdDSA signature"
grep -qF "Halcyon-$VERSION.zip" "$OUT/updates/appcast.xml" \
    || fail "the appcast does not list Halcyon-$VERSION.zip"
python3 "$UPDATE_CONFIG" validate-appcast "$OUT/updates/appcast.xml" "$BUILD" \
    || fail "the generated appcast is missing the selected channel update or trusted seed entries"

printf '\nRelease %s (build %s, channel %s) is ready in %s\n' "$VERSION" "$BUILD" "$CHANNEL" "$OUT"
printf 'Persistent feed index: %s\n' "$FEED_URL"
printf 'Update archive prefix: %s\n' "$DOWNLOAD_PREFIX"
if [ "$CHANNEL" = beta ]; then
    printf 'After pushing an unused tag for this build, attach the signed DMG to a GitHub prerelease:\n'
    printf '  gh release create %s --verify-tag --repo %s --prerelease --latest=false "%s"\n' \
        "$TAG-beta.$BUILD" "$REPOSITORY" "$DMG"
    printf 'For automatic beta updates, publish the ZIP at the configured download prefix and the appcast at the persistent feed URL.\n'
else
    printf 'Publish it using the existing formal GitHub release flow:\n'
    printf '  gh release create %s --repo %s --title "清晏 · Halcyon %s" \\\n' "$TAG" "$REPOSITORY" "$VERSION"
    printf '    "%s" "%s" "%s"\n' "$DMG" "$OUT/updates/Halcyon-$VERSION.zip" "$OUT/updates/appcast.xml"
    printf 'Ensure the updated appcast is published at the persistent feed URL: %s\n' "$FEED_URL"
fi

