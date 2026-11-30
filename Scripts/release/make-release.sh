#!/bin/sh
# Website release: Developer ID signing → notarization → stapling → zip and dmg → Sparkle
# appcast. Publishing the files is a separate, deliberate step printed at the end.
#
#   HALCYON_DEVELOPER_ID="Developer ID Application: <Name> (<TEAMID>)" \
#   HALCYON_NOTARY_PROFILE=halcyon-notary \
#   sh Scripts/release/make-release.sh
#
# Optional: HALCYON_SPARKLE_ACCOUNT (generate_keys account, default "fanfold"), HALCYON_ARCHS
# (default "arm64 x86_64"), HALCYON_ALLOW_DIRTY=1 to release from uncommitted changes.
# One-time setup and the publishing step: docs/release/RELEASING.md.
# Output in dist/<version>/: Halcyon-<version>.dmg, Halcyon-<version>-dSYMs.zip (keep, do not
# publish) and updates/{Halcyon-<version>.zip,appcast.xml}.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
PLIST=/usr/libexec/PlistBuddy
REPOSITORY=Serein-Zhang/Halcyon
ACCOUNT=${HALCYON_SPARKLE_ACCOUNT:-fanfold}

fail() {
    printf 'make-release: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 0 ] || fail "takes no arguments; configure it with the environment variables in its header"

# Preconditions, all checked before anything is built or uploaded to Apple.
IDENTITY=${HALCYON_DEVELOPER_ID:-}
NOTARY_PROFILE=${HALCYON_NOTARY_PROFILE:-}
case "$IDENTITY" in
    "Developer ID Application: "*" ("??????????")") ;;
    "") fail "set HALCYON_DEVELOPER_ID to the full name of a Developer ID Application identity" ;;
    *) fail "HALCYON_DEVELOPER_ID is not a 'Developer ID Application: <Name> (<TEAMID>)' identity: $IDENTITY" ;;
esac
/usr/bin/security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\"" \
    || fail "no valid '$IDENTITY' certificate with its private key in the keychain"
[ -n "$NOTARY_PROFILE" ] || fail "set HALCYON_NOTARY_PROFILE (create it once with: xcrun notarytool store-credentials)"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format json >/dev/null \
    || fail "notarytool cannot use keychain profile '$NOTARY_PROFILE'"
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
OUT="$ROOT/dist/$VERSION"
[ ! -e "$OUT" ] || fail "$OUT already exists; bump the version in Resources/App/Info.plist or move the old output"
TAG="v$VERSION"

HALCYON_SIGN_IDENTITY="$IDENTITY" HALCYON_ARCHS="${HALCYON_ARCHS:-arm64 x86_64}" \
    sh "$ROOT/Scripts/build/build-app.sh" release

WORK=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
APP="$WORK/Halcyon.app"
ditto "$ROOT/.build/Halcyon.app" "$APP"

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
    xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait \
        --output-format json > "$WORK/notary.json" || true
    status=$(plutil -extract status raw -o - "$WORK/notary.json" 2>/dev/null || echo unknown)
    if [ "$status" != Accepted ]; then
        if id=$(plutil -extract id raw -o - "$WORK/notary.json" 2>/dev/null); then
            xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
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

mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Halcyon.app"
ln -s /Applications "$WORK/dmg/Applications"
DMG="$OUT/Halcyon-$VERSION.dmg"
hdiutil create -volname "Halcyon $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO "$DMG"
/usr/bin/codesign --sign "$IDENTITY" --timestamp "$DMG"
notarize "$DMG"
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"

# Signs the archive with the EdDSA key from the login keychain and writes updates/appcast.xml.
"$SPARKLE_BIN/generate_appcast" --account "$ACCOUNT" \
    --download-url-prefix "https://github.com/$REPOSITORY/releases/download/$TAG/" \
    --full-release-notes-url "https://github.com/$REPOSITORY/releases/tag/$TAG" \
    "$OUT/updates"
grep -q 'sparkle:edSignature=' "$OUT/updates/appcast.xml" || fail "the appcast has no EdDSA signature"
grep -qF "Halcyon-$VERSION.zip" "$OUT/updates/appcast.xml" \
    || fail "the appcast does not list Halcyon-$VERSION.zip"

printf '\nRelease %s (build %s) is ready in %s\n' "$VERSION" "$BUILD" "$OUT"
printf 'Publish it (the feed URL serves appcast.xml from the latest release):\n'
printf '  gh release create %s --repo %s --title "清晏 · Halcyon %s" \\\n' "$TAG" "$REPOSITORY" "$VERSION"
printf '    "%s" "%s" "%s"\n' "$DMG" "$OUT/updates/Halcyon-$VERSION.zip" "$OUT/updates/appcast.xml"
