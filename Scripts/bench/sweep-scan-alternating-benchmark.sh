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
  sh Scripts/bench/sweep-scan-alternating-benchmark.sh --precompiled
      --scope group|data|autodesk --baseline-service OUTPUT --new-service OUTPUT
      --prototype-output OUTPUT [--groups N] [--autodesk-root PATH]

The existing mode compiles its own binaries and runs at least two groups per
selected scope. Each group is serialized by /tmp/halcyon-perf/bench.lock;
compilation remains outside the lock.

The --precompiled mode reuses private OUTPUT workspaces returned by
sweep-scan-benchmark.sh service-compile and parallel-compile. It runs baseline
cold service 16 ms, new cold service 16 ms, then the same-scope raw prototype
with 15 workers. Each round is bracketed by uptime and retains raw metrics.
Groups defaults to 2; use --groups 5 for the formal acceptance sample. This
mode accepts one scope per run: group (sealed System + Data), data (startup
Data), or autodesk (the supplied Autodesk root). Before use, both service
workspaces must have no service-index-<scope> slot. Each new slot is moved to
a unique sibling name after its round; the harness does not delete it.

The Autodesk root defaults to $HOME/Library/Application Support/Autodesk.
Source-root defaults to the project containing this script. Private outputs
and indexes stay in sweep-scan-benchmark.sh workspaces; use its cleanup
command when those workspaces are no longer needed.
' >&2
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

run_benchmark() {
    workspace=$1
    shift
    workspace_tmpdir=${workspace%/*}
    [ -n "$workspace_tmpdir" ] || workspace_tmpdir=/
    TMPDIR="$workspace_tmpdir" sh "$BENCH" "$@"
}
cleanup_workspace() {
    [ -n "$1" ] || return 0
    sh "$BENCH" cleanup "$1" >/dev/null 2>&1 || :
}

run_locked_legacy_group() {
    /usr/bin/lockf -k "$MACHINE_LOCK" /bin/sh "$SCRIPT_PATH" --_locked-legacy-group "$@"
}

run_locked_precompiled_group() {
    /usr/bin/lockf -k "$MACHINE_LOCK" /bin/sh "$SCRIPT_PATH" --_locked-precompiled-group "$@"
}

run_precompiled_service_round() {
    label=$1
    output=$2
    scope_argument=$3
    scope_index=$4
    group_number=$5
    run_id=$6
    variant=$7
    index_slot=$output/service-index-$scope_index
    [ ! -e "$index_slot" ] && [ ! -L "$index_slot" ] ||
        fail "refusing pre-existing service index slot: $index_slot"

    status=0
    run_round "$label" run_benchmark "$output" service "$output" "$scope_argument" cold 16 || status=$?
    if [ -e "$index_slot" ] || [ -L "$index_slot" ]; then
        [ -d "$index_slot" ] && [ ! -L "$index_slot" ] ||
            fail "cold service created an unexpected index slot: $index_slot"
        moved_slot=$output/service-index-$scope_index.round-$run_id-$group_number-$variant
        [ ! -e "$moved_slot" ] && [ ! -L "$moved_slot" ] ||
            fail "refusing to replace an existing round index: $moved_slot"
        mv -- "$index_slot" "$moved_slot" || fail "cannot move round index slot: $index_slot"
        printf 'service_index_moved=%s\n' "$moved_slot"
    elif [ "$status" -eq 0 ]; then
        fail "cold service did not create its index slot: $index_slot"
    fi
    return "$status"
}

precompiled_run_id_available() {
    candidate=$1
    candidate_group=1
    while [ "$candidate_group" -le "$groups" ]; do
        baseline_slot=$baseline_service_out/service-index-$service_index_scope.round-$candidate-$candidate_group-baseline
        new_slot=$new_service_out/service-index-$service_index_scope.round-$candidate-$candidate_group-new
        if [ -e "$baseline_slot" ] || [ -L "$baseline_slot" ] ||
           [ -e "$new_slot" ] || [ -L "$new_slot" ]; then
            return 1
        fi
        candidate_group=$((candidate_group + 1))
    done
    return 0
}

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
SCRIPT_PATH=$SCRIPT_DIR/sweep-scan-alternating-benchmark.sh
BENCH=$SCRIPT_DIR/sweep-scan-benchmark.sh
MACHINE_LOCK=/tmp/halcyon-perf/bench.lock
PROJECT_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
source_root=$PROJECT_ROOT
autodesk_root="${HOME:?}/Library/Application Support/Autodesk"
selected_scope=group
groups=2
prototype_out=
scan_out=
service_out=
precompiled_mode=0
baseline_service_out=
new_service_out=
prototype_work=
service_index_scope=
precompiled_scope_argument=
run_id=

case "${1:-}" in
    --_locked-legacy-group)
        shift
        [ "$#" -eq 6 ] || usage
        scope_name=$1
        scope_path=$2
        group_number=$3
        prototype_out=$4
        scan_out=$5
        service_out=$6
        printf '\nmachine_lock_acquired scope=%s group=%s\n' "$scope_name" "$group_number"
        run_round "$scope_name.$group_number.prototype_before" run_benchmark "$prototype_out" \
            parallel "$prototype_out" "$scope_path" 15
        run_round "$scope_name.$group_number.product_scan_only" run_benchmark "$scan_out" \
            scan "$scan_out" "$scope_path" plain
        run_round "$scope_name.$group_number.prototype_after" run_benchmark "$prototype_out" \
            parallel "$prototype_out" "$scope_path" 15
        run_round "$scope_name.$group_number.product_service_cold" run_benchmark "$service_out" \
            service "$service_out" "$scope_path" cold 16
        run_round "$scope_name.$group_number.product_service_indexed_rescan" run_benchmark "$service_out" \
            service "$service_out" "$scope_path" warm 16
        exit 0
        ;;
    --_locked-precompiled-group)
        shift
        [ "$#" -eq 8 ] || usage
        scope_name=$1
        scope_argument=$2
        service_index_scope=$3
        group_number=$4
        run_id=$5
        baseline_service_out=$6
        new_service_out=$7
        prototype_work=$8
        printf '\nmachine_lock_acquired scope=%s group=%s\n' "$scope_name" "$group_number"
        run_precompiled_service_round "$scope_name.$group_number.baseline_cold16" "$baseline_service_out" \
            "$scope_argument" "$service_index_scope" "$group_number" "$run_id" baseline
        run_precompiled_service_round "$scope_name.$group_number.new_cold16" "$new_service_out" \
            "$scope_argument" "$service_index_scope" "$group_number" "$run_id" new
        run_round "$scope_name.$group_number.raw_prototype_15" run_benchmark "$prototype_work" \
            parallel "$prototype_work" "$scope_argument" 15
        exit 0
        ;;
esac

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
        --precompiled)
            precompiled_mode=1
            shift
            ;;
        --baseline-service)
            [ "$#" -ge 2 ] || usage
            baseline_service_out=$2
            shift 2
            ;;
        --new-service)
            [ "$#" -ge 2 ] || usage
            new_service_out=$2
            shift 2
            ;;
        --prototype-output)
            [ "$#" -ge 2 ] || usage
            prototype_work=$2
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
if [ "$precompiled_mode" -eq 1 ] && [ "$selected_scope" = all ]; then
    fail '--precompiled accepts one scope: group, data, or autodesk'
fi
if [ "$selected_scope" = autodesk ] ||
   { [ "$selected_scope" = all ] && [ "$precompiled_mode" -eq 0 ]; }; then
    resolve_directory "$autodesk_root"
    autodesk_root=$physical
fi
if [ "$precompiled_mode" -eq 1 ]; then
    [ -n "$baseline_service_out" ] || fail '--baseline-service is required with --precompiled'
    [ -n "$new_service_out" ] || fail '--new-service is required with --precompiled'
    [ -n "$prototype_work" ] || fail '--prototype-output is required with --precompiled'
    [ ! -L "$baseline_service_out" ] || fail "refusing symlinked output directory: $baseline_service_out"
    resolve_directory "$baseline_service_out"
    baseline_service_out=$physical
    [ ! -L "$new_service_out" ] || fail "refusing symlinked output directory: $new_service_out"
    resolve_directory "$new_service_out"
    new_service_out=$physical
    [ ! -L "$prototype_work" ] || fail "refusing symlinked output directory: $prototype_work"
    resolve_directory "$prototype_work"
    prototype_work=$physical
    [ "$baseline_service_out" != "$new_service_out" ] &&
        [ "$baseline_service_out" != "$prototype_work" ] &&
        [ "$new_service_out" != "$prototype_work" ] ||
        fail 'baseline, new service, and prototype workspaces must be distinct'
    case "$selected_scope" in
        group)
            precompiled_scope_argument=--startup-group
            service_index_scope=--startup-group
            ;;
        data)
            precompiled_scope_argument=--startup-volume
            service_index_scope=--startup-volume
            ;;
        autodesk)
            precompiled_scope_argument=$autodesk_root
            service_index_scope=folder
            ;;
    esac
    [ -f "$baseline_service_out/sweep-service-benchmark" ] &&
        [ -x "$baseline_service_out/sweep-service-benchmark" ] ||
        fail "missing compiled baseline service: $baseline_service_out/sweep-service-benchmark"
    [ -f "$new_service_out/sweep-service-benchmark" ] &&
        [ -x "$new_service_out/sweep-service-benchmark" ] ||
        fail "missing compiled new service: $new_service_out/sweep-service-benchmark"
    [ -f "$prototype_work/sweep-parallel-prototype" ] &&
        [ -x "$prototype_work/sweep-parallel-prototype" ] ||
        fail "missing compiled raw prototype: $prototype_work/sweep-parallel-prototype"
    for service_output in "$baseline_service_out" "$new_service_out"; do
        index_slot=$service_output/service-index-$service_index_scope
        [ ! -e "$index_slot" ] && [ ! -L "$index_slot" ] ||
            fail "refusing pre-existing service index slot: $index_slot"
    done
    run_id=$(/bin/date +%s).$$
    collision=0
    while ! precompiled_run_id_available "$run_id"; do
        collision=$((collision + 1))
        run_id=$(/bin/date +%s).$$.$collision
    done
else
    resolve_directory "$source_root"
    source_root=$physical
    scanner_sources=$source_root/Sources/HalcyonPlatform/Sweep
    service_sources=$source_root/Sources
    [ -d "$scanner_sources" ] && [ -d "$service_sources" ] ||
        fail '--source-root must contain Sources/HalcyonPlatform/Sweep and Sources/HalcyonCore'
fi

mkdir -p "${MACHINE_LOCK%/*}" || fail "cannot create machine lock directory: ${MACHINE_LOCK%/*}"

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

if [ "$precompiled_mode" -eq 0 ]; then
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
fi

run_scope() {
    scope_name=$1
    scope_path=$2
    group=1
    while [ "$group" -le "$groups" ]; do
        printf '\ngroup_begin=%s.%s\n' "$scope_name" "$group"
        service_out=$(sh "$BENCH" service-compile --sources "$service_sources" "$scope_path") ||
            fail "service compile failed for $scope_name group $group"
        run_locked_legacy_group "$scope_name" "$scope_path" "$group" "$prototype_out" "$scan_out" "$service_out" ||
            fail "measurement failed for $scope_name group $group"
        cleanup_workspace "$service_out"
        service_out=
        printf 'group_end=%s.%s\n' "$scope_name" "$group"
        group=$((group + 1))
    done
}

run_precompiled_scope() {
    scope_name=$1
    scope_argument=$2
    scope_index=$3
    group=1
    while [ "$group" -le "$groups" ]; do
        printf '\ngroup_begin=%s.%s\n' "$scope_name" "$group"
        run_locked_precompiled_group "$scope_name" "$scope_argument" "$scope_index" "$group" "$run_id" \
            "$baseline_service_out" "$new_service_out" "$prototype_work" ||
            fail "measurement failed for $scope_name group $group"
        printf 'group_end=%s.%s\n' "$scope_name" "$group"
        group=$((group + 1))
    done
}

if [ "$precompiled_mode" -eq 1 ]; then
    case "$selected_scope" in
        group) run_precompiled_scope system_data_group "$precompiled_scope_argument" "$service_index_scope" ;;
        data) run_precompiled_scope data "$precompiled_scope_argument" "$service_index_scope" ;;
        autodesk) run_precompiled_scope autodesk "$precompiled_scope_argument" "$service_index_scope" ;;
    esac
else
    if [ "$selected_scope" = group ] || [ "$selected_scope" = all ]; then
        run_scope system_data_group --startup-group
    fi
    if [ "$selected_scope" = data ] || [ "$selected_scope" = all ]; then
        run_scope data --startup-volume
    fi
    if [ "$selected_scope" = autodesk ] || [ "$selected_scope" = all ]; then
        run_scope autodesk "$autodesk_root"
    fi
fi
printf '\nbenchmark_complete groups_per_scope=%s selected_scope=%s\n' "$groups" "$selected_scope"
