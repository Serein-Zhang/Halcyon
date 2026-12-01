#!/bin/sh
set -eu

fail() {
    printf 'sweep-scan-benchmark: %s\n' "$1" >&2
    exit 1
}

if [ "${1:-}" = --index ]; then
    mode=indexed
    shift
else
    mode=baseline
fi
[ "$#" -ge 2 ] || fail 'usage: sh Scripts/bench/sweep-scan-benchmark.sh [--index] SOURCE_DIR SCAN_DIR [SCAN_DIR ...]'

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/../.." && pwd -P)
SOURCE=$(CDPATH='' cd -- "$1" && pwd -P) || fail "not a source directory: $1"
shift

BUILD="$ROOT/.build"
BENCH="$BUILD/sweep-bench"
[ ! -L "$BUILD" ] && [ ! -L "$BENCH" ] || fail 'refusing symlinked benchmark output path'
for directory do
    physical=$(CDPATH='' cd -- "$directory" && pwd -P) || fail "not a scan directory: $directory"
    case "$BENCH/" in
        "${physical%/}/"*) fail "scan directory contains benchmark output: $physical" ;;
    esac
done
umask 077
mkdir -p "$BENCH"
WORK=$(mktemp -d "$BENCH/run.XXXXXX")
TMPDIR="$WORK"
SQLITE_TMPDIR="$WORK"
export TMPDIR SQLITE_TMPDIR
BINARY="$WORK/sweep-scan-benchmark"

printf 'mode=%s macOS=%s arch=%s source=%s output=%s\n' \
    "$mode" "$(sw_vers -productVersion)" "$(uname -m)" "$SOURCE" "$WORK"
xcrun swiftc --version
printf 'clock=DispatchTime.uptimeNanoseconds cpu=getrusage(RUSAGE_SELF) allocated_and_logical_unit=bytes\n'
printf 'cold=first_scan_with_empty_or_no_index warm=second_scan_in_same_process OS_caches_not_flushed\n'
printf 'workload=folder_scan_without_owner_resolution_or_deletion diagnostic_fts_runs_after_both_scans\n'
printf 'fts=physical_xdev; counts_include_root_and_errors_but_exclude_postorder; nostat_still_may_fetch_metadata\n'

# Compile the same sweep sources for both variants, without starting SwiftPM.
if [ "$mode" = indexed ]; then
    define=-DSWEEP_SCAN_INDEX
else
    define=
fi
xcrun swiftc -O -whole-module-optimization -package-name Halcyon ${define:+"$define"} \
    -module-cache-path "$WORK/module-cache" \
    "$SOURCE"/*.swift "$SCRIPT_DIR/sweep-scan-benchmark.swift" -o "$BINARY"

for directory do
    physical=$(CDPATH='' cd -- "$directory" && pwd -P)
    if [ "$mode" = indexed ]; then
        index=$(mktemp -d "$WORK/index.XXXXXX")
        "$BINARY" "$physical" "$index"
    else
        "$BINARY" "$physical"
    fi
done
