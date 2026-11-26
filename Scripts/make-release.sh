#!/bin/sh
# Direct (website) release: Developer ID signing → notarization → stapling → zip and dmg → Sparkle
# appcast. Publishing the files is a separate, deliberate step printed at the end.
#
#   FANFOLD_DEVELOPER_ID="Developer ID Application: <Name> (<TEAMID>)" \
#   FANFOLD_NOTARY_PROFILE=<notarytool keychain profile> \
#   sh Scripts/make-release.sh
#
# Optional: FANFOLD_SPARKLE_ACCOUNT (generate_keys account, default "fanfold"), FANFOLD_ARCHS
# (default "arm64 x86_64"), FANFOLD_ALLOW_DIRTY=1 to release from uncommitted changes.
# One-time setup and the publishing step: docs/RELEASING.md.
# Output in dist/<version>/: Fanfold-<version>.dmg, Fanfold-<version>-dSYMs.zip (keep, do not
# publish) and updates/{Fanfold-<version>.zip,appcast.xml}.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd)
PLIST=/usr/libexec/PlistBuddy
REPOSITORY=Serein-Zhang/SereinFan
ACCOUNT=${FANFOLD_SPARKLE_ACCOUNT:-fanfold}

fail() {
    printf 'make-release: %s\n' "$1" >&2
    exit 1
}
[ "$#" -eq 0 ] || fail "takes no arguments; configure it with the environment variables in its header"

# Preconditions, all checked before anything is built or uploaded to Apple.
IDENTITY=${FANFOLD_DEVELOPER_ID:-}
NOTARY_PROFILE=${FANFOLD_NOTARY_PROFILE:-}
case "$IDENTITY" in
    "Developer ID Application: "*" ("??????????")") ;;
    "") fail "set FANFOLD_DEVELOPER_ID to the full name of a Developer ID Application identity" ;;
    *) fail "FANFOLD_DEVELOPER_ID is not a 'Developer ID Application: <Name> (<TEAMID>)' identity: $IDENTITY" ;;
esac
/usr/bin/security find-identity -v -p codesigning | grep -qF "\"$IDENTITY\"" \
    || fail "no valid '$IDENTITY' certificate with its private key in the keychain"
[ -n "$NOTARY_PROFILE" ] || fail "set FANFOLD_NOTARY_PROFILE (create it once with: xcrun notarytool store-credentials)"
xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" --output-format json >/dev/null \
    || fail "notarytool cannot use keychain profile '$NOTARY_PROFILE'"
if [ -z "${FANFOLD_ALLOW_DIRTY:-}" ] && [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
    fail "the working tree has uncommitted changes; commit them or set FANFOLD_ALLOW_DIRTY=1"
fi

swift package --package-path "$ROOT" resolve
SPARKLE_BIN="$ROOT/.build/artifacts/sparkle/Sparkle/bin"
[ -x "$SPARKLE_BIN/generate_appcast" ] || fail "Sparkle tools missing at $SPARKLE_BIN"
FEED_KEY=$("$PLIST" -c 'Print :SUPublicEDKey' "$ROOT/Resources/Info-Direct.plist")
KEYCHAIN_KEY=$("$SPARKLE_BIN/generate_keys" --account "$ACCOUNT" -p) \
    || fail "no Sparkle EdDSA key for account '$ACCOUNT' in the login keychain"
[ "$KEYCHAIN_KEY" = "$FEED_KEY" ] \
    || fail "the keychain's Sparkle key ($KEYCHAIN_KEY) does not match SUPublicEDKey in Info-Direct.plist ($FEED_KEY)"

VERSION=$("$PLIST" -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")
BUILD=$("$PLIST" -c 'Print :CFBundleVersion' "$ROOT/Resources/Info.plist")
OUT="$ROOT/dist/$VERSION"
[ ! -e "$OUT" ] || fail "$OUT already exists; bump the version in Resources/Info.plist or move the old output"
TAG="v$VERSION"

FANFOLD_SIGN_IDENTITY="$IDENTITY" FANFOLD_ARCHS="${FANFOLD_ARCHS:-arm64 x86_64}" \
    sh "$ROOT/Scripts/build-app.sh" release direct

WORK=$(mktemp -d "${TMPDIR:-/tmp}/fanfold-release.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM
APP="$WORK/Fanfold.app"
ditto "$ROOT/.build/Fanfold.app" "$APP"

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

ditto -c -k --keepParent "$APP" "$WORK/Fanfold-notarize.zip"
notarize "$WORK/Fanfold-notarize.zip"
xcrun stapler staple "$APP"
xcrun stapler validate "$APP"
spctl --assess --type execute --verbose=2 "$APP"

mkdir -p "$OUT/updates"
# Sparkle installs from this archive; it is made after stapling so the ticket travels with it.
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/updates/Fanfold-$VERSION.zip"

# The shipped binaries are stripped; keep the matching dSYMs to symbolicate crash reports.
uuids() { xcrun dwarfdump --uuid "$1" | awk '{ print $2, $3 }' | sort; }
DSYMS="$ROOT/.build/Fanfold.dSYMs"
[ "$(uuids "$APP/Contents/MacOS/SereinFan")" = "$(uuids "$DSYMS/SereinFan.dSYM")" ] \
    || fail "the SereinFan dSYM does not match the app"
ditto -c -k --keepParent "$DSYMS" "$OUT/Fanfold-$VERSION-dSYMs.zip"

mkdir "$WORK/dmg"
ditto "$APP" "$WORK/dmg/Fanfold.app"
ln -s /Applications "$WORK/dmg/Applications"
DMG="$OUT/Fanfold-$VERSION.dmg"
hdiutil create -volname "Fanfold $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO "$DMG"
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
grep -qF "Fanfold-$VERSION.zip" "$OUT/updates/appcast.xml" \
    || fail "the appcast does not list Fanfold-$VERSION.zip"

printf '\nRelease %s (build %s) is ready in %s\n' "$VERSION" "$BUILD" "$OUT"
printf 'Publish it (the feed URL serves appcast.xml from the latest release):\n'
printf '  gh release create %s --repo %s --title "折扇 · Fanfold %s" \\\n' "$TAG" "$REPOSITORY" "$VERSION"
printf '    "%s" "%s" "%s"\n' "$DMG" "$OUT/updates/Fanfold-$VERSION.zip" "$OUT/updates/appcast.xml"
