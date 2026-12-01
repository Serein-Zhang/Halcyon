#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
mkdir -p "${1:-.build/ui-snapshots}"
directory=$(cd "${1:-.build/ui-snapshots}" && pwd -P)
HALCYON_UI_SNAPSHOT_DIR="$directory" swift test --package-path "$root" --filter UISnapshotRenderer
sh "$root/Tests/HalcyonWidgetSnapshots/render.sh" "$directory/widget"
printf 'Snapshots: %s\n' "$directory"
