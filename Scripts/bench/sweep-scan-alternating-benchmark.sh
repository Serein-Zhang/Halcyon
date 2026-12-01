#!/bin/sh
set -eu
export LC_ALL=C

fail() {
    printf 'sweep-scan-alternating-benchmark: %s\n' "$1" >&2
    exit 1
}

usage() {
    # shellcheck disable=SC2016 # The help names $HOME literally.
    printf '%s\n' '
usage:
  sh Scripts/bench/sweep-scan-alternating-benchmark.sh [--scope group|data|autodesk|all] [--groups N]
      [--autodesk-root PATH] [--source-root PROJECT_ROOT]

Runs at least two independent groups per selected scope, in this order:
  prototype 15 workers, product scan-only (no index), prototype 15 workers,
  real LiveSweepService event stream cold-index, indexed rescan in a new process.
Each measured round is bracketed by uptime. Scope defaults to group
(--startup-group, sealed System + Data); data selects only startup Data,
autodesk selects only the Autodesk root, and all runs all three. Groups means
repetitions per selected scope and defaults to 2. The Autodesk root defaults
to $HOME/Library/Application Support/Autodesk. Source-root defaults to the
project containing this script; pass an old checkout root to benchmark that
source with the same harness. No synthetic fixtures are created. Private
binaries, indexes and logs use existing TMPDIR workspaces; they are visible to
Data scans, while Autodesk scans remain untouched. This entry cleans every
workspace on exit.

For JSONL path comparisons, separately run scan with
SWEEP_BENCH_NODE_SNAPSHOT=1 and compare the two snapshot files using
sweep-scan-benchmark.sh compare.' >&2
    exit 64
}

resolve_directory() {
    physical=$(CDPATH='' cd -P -- "$1" && pwd -P && printf .) || fail "not a directory: $1"
    physical=${physical%??}
}

run_round() {
    label=$1
    shift
    printf '\nround_begin=%s\n' "$label"
    /usr/bin/uptime
    status=0
    "$@" || status=$?
    /usr/bin/uptime
    printf 'round_end=%s exit_status=%s\n' "$label" "$status"
    return "$status"
}

cleanup_workspace() {
    [ -n "$1" ] || return 0
    sh "$BENCH" cleanup "$1" >/dev/null 2>&1 || :
}

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
BENCH=$SCRIPT_DIR/sweep-scan-benchmark.sh
PROJECT_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
source_root=$PROJECT_ROOT
autodesk_root=${HOME:?}/Library/Application Support/Autodesk
selected_scope=group
groups=2
prototype_out=
scan_out=
service_out=

while [ "$#" -gt 0 ]; do
    case "$1" in
        --scope)
            [ "$#" -ge 2 ] || usage
            selected_scope=$2
            shift 2
            ;;
        --groups)
            [ "$#" -ge 2 ] || usage
            groups=$2
            shift 2
            ;;
        --autodesk-root)
            [ "$#" -ge 2 ] || usage
            autodesk_root=$2
            shift 2
            ;;
        --source-root)
            [ "$#" -ge 2 ] || usage
            source_root=$2
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            usage
            ;;
    esac
done

case "$selected_scope" in group|data|autodesk|all) ;; *) fail '--scope must be group, data, autodesk, or all' ;; esac
case "$groups" in ''|0*|*[!0-9]*) fail '--groups must be an integer of at least 2 without a leading zero' ;; esac
[ "$groups" -ge 2 ] || fail '--groups must be at least 2'
resolve_directory "$source_root"
source_root=$physical
scanner_sources=$source_root/Sources/HalcyonPlatform/Sweep
service_sources=$source_root/Sources
[ -d "$scanner_sources" ] && [ -d "$service_sources" ] ||
    fail '--source-root must contain Sources/HalcyonPlatform/Sweep and Sources/HalcyonCore'
if [ "$selected_scope" = autodesk ] || [ "$selected_scope" = all ]; then
    resolve_directory "$autodesk_root"
    autodesk_root=$physical
fi

cleanup() {
    status=$?
    trap - EXIT HUP INT TERM
    cleanup_workspace "$service_out"
    cleanup_workspace "$scan_out"
    cleanup_workspace "$prototype_out"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' HUP INT TERM

case "$selected_scope" in
    group)
        prototype_out=$(sh "$BENCH" parallel-compile --startup-group) || fail 'prototype compile failed'
        scan_out=$(sh "$BENCH" compile --reuse-index "$scanner_sources" --startup-group) || fail 'scanner compile failed'
        ;;
    data)
        prototype_out=$(sh "$BENCH" parallel-compile --startup-volume) || fail 'prototype compile failed'
        scan_out=$(sh "$BENCH" compile --reuse-index "$scanner_sources" --startup-volume) || fail 'scanner compile failed'
        ;;
    autodesk)
        prototype_out=$(sh "$BENCH" parallel-compile "$autodesk_root") || fail 'prototype compile failed'
        scan_out=$(sh "$BENCH" compile --reuse-index "$scanner_sources" "$autodesk_root") || fail 'scanner compile failed'
        ;;
    all)
        prototype_out=$(sh "$BENCH" parallel-compile --startup-group --startup-volume "$autodesk_root") ||
            fail 'prototype compile failed'
        scan_out=$(sh "$BENCH" compile --reuse-index "$scanner_sources" --startup-group --startup-volume "$autodesk_root") ||
            fail 'scanner compile failed'
        ;;
esac

run_scope() {
    scope_name=$1
    scope_path=$2
    group=1
    while [ "$group" -le "$groups" ]; do
        printf '\ngroup_begin=%s.%s\n' "$scope_name" "$group"
        service_out=$(sh "$BENCH" service-compile --sources "$service_sources" "$scope_path") ||
            fail "service compile failed for $scope_name group $group"
        run_round "$scope_name.$group.prototype_before" sh "$BENCH" parallel "$prototype_out" "$scope_path" 15
        run_round "$scope_name.$group.product_scan_only" sh "$BENCH" scan "$scan_out" "$scope_path" plain
        run_round "$scope_name.$group.prototype_after" sh "$BENCH" parallel "$prototype_out" "$scope_path" 15
        run_round "$scope_name.$group.product_service_cold" sh "$BENCH" service "$service_out" "$scope_path" cold 16
        run_round "$scope_name.$group.product_service_indexed_rescan" sh "$BENCH" service "$service_out" "$scope_path" warm 16
        cleanup_workspace "$service_out"
        service_out=
        printf 'group_end=%s.%s\n' "$scope_name" "$group"
        group=$((group + 1))
    done
}

if [ "$selected_scope" = group ] || [ "$selected_scope" = all ]; then
    run_scope system_data_group --startup-group
fi
if [ "$selected_scope" = data ] || [ "$selected_scope" = all ]; then
    run_scope data --startup-volume
fi
if [ "$selected_scope" = autodesk ] || [ "$selected_scope" = all ]; then
    run_scope autodesk "$autodesk_root"
fi
printf '\nbenchmark_complete groups_per_scope=%s selected_scope=%s\n' "$groups" "$selected_scope"
