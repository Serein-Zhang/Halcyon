#!/bin/sh
# Builds a minimal stand-in Halcyon.app (real Info.plist and icon, stub executable) for exercising
# build-dmg.sh and dmg-check.sh without a release build.
#
#   sh Scripts/release/dmg-fixture.sh <folder>   # writes <folder>/Halcyon.app
set -eu

[ "$#" -eq 1 ] || { echo "usage: sh Scripts/release/dmg-fixture.sh <folder>" >&2; exit 1; }
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
APP="$1/Halcyon.app"
[ ! -e "$APP" ] || { echo "dmg-fixture: $APP already exists" >&2; exit 1; }

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/Resources/App/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/App/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
EXECUTABLE=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$APP/Contents/Info.plist")
printf '#!/bin/sh\nexit 0\n' > "$APP/Contents/MacOS/$EXECUTABLE"
chmod 755 "$APP/Contents/MacOS/$EXECUTABLE"
echo "$APP"
