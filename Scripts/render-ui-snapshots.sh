#!/bin/sh
set -eu
mkdir -p "${1:-.build/ui-snapshots}"
directory=$(cd "${1:-.build/ui-snapshots}" && pwd -P)
HALCYON_UI_SNAPSHOT_DIR="$directory" swift test --filter UISnapshotRenderer
printf 'Snapshots: %s\n' "$directory"
