#!/bin/sh
set -eu

fail() {
    printf 'sweep-delete-action-five-groups: %s\n' "$1" >&2
    exit 1
}

SCRIPT_PATH=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)/$(basename -- "$0")
LOCK=/tmp/halcyon-perf/bench.lock
LOG_ROOT=/tmp/halcyon-perf/action
if [ "$#" -ge 2 ] && [ "$1" = --_locked-token ] && \
   [ -n "${SWEEP_DELETE_ACTION_FIVE_LOCK_TOKEN:-}" ] && [ "$2" = "$SWEEP_DELETE_ACTION_FIVE_LOCK_TOKEN" ]; then
    shift 2
else
    mkdir -p "$LOG_ROOT"
    LOG_ROOT=$(CDPATH='' cd -P -- "$LOG_ROOT" && pwd -P)
    STAMP=$(date '+%Y%m%dT%H%M%S')
    LOG="$LOG_ROOT/sweep-delete-action-five-$STAMP-$$.log"
    {
        printf 'command='; printf '%s ' "$SCRIPT_PATH" "$@"; printf '\n'
        printf 'host='; sw_vers -productVersion; uname -m
        printf 'uptime_before_lock='; /usr/bin/uptime
    } > "$LOG"
    TOKEN=$(uuidgen) || fail 'cannot create per-run lock token'
    set +e
    lockf -k "$LOCK" env SWEEP_DELETE_ACTION_FIVE_LOCK_TOKEN="$TOKEN" \
        "$SCRIPT_PATH" --_locked-token "$TOKEN" "$@" >> "$LOG" 2>&1
    status=$?
    set -e
    {
        printf 'uptime_after_lock='; /usr/bin/uptime
        printf 'exit_status=%s\n' "$status"
    } >> "$LOG"
    printf 'sweep-delete-action-five-groups: raw_log=%s\n' "$LOG" >&2
    cat "$LOG"
    exit "$status"
fi

[ "$#" -ge 1 ] || {
    printf 'Usage: sh Scripts/bench/sweep-delete-action-five-groups.sh BASELINE_COMMIT [--shape all|multi|deep|wide] [CURRENT_SOURCE_ROOT]\n' >&2
    exit 64
}
BASELINE_COMMIT=$1
shift
case "$BASELINE_COMMIT" in *[!0123456789abcdefABCDEF]*|'') fail 'baseline must be a hexadecimal commit id' ;; esac
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
PROJECT_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
CURRENT_SOURCE=$PROJECT_ROOT
CURRENT_SOURCE_ARG=
SHAPE_FILTER=all
while [ "$#" -gt 0 ]; do
    case "$1" in
        --shape)
            [ "$#" -ge 2 ] || fail '--shape requires all, multi, deep, or wide'
            SHAPE_FILTER=$2
            case "$SHAPE_FILTER" in all|multi|deep|wide) ;; *) fail '--shape must be all, multi, deep, or wide' ;; esac
            shift 2
            ;;
        -h|--help)
            printf 'Usage: sh Scripts/bench/sweep-delete-action-five-groups.sh BASELINE_COMMIT [--shape all|multi|deep|wide] [CURRENT_SOURCE_ROOT]\n'
            exit 0
            ;;
        *)
            [ -z "$CURRENT_SOURCE_ARG" ] || fail 'only one current source root is accepted'
            CURRENT_SOURCE_ARG=$1
            shift
            ;;
    esac
done
if [ -n "$CURRENT_SOURCE_ARG" ]; then
    case "$CURRENT_SOURCE_ARG" in /*) ;; *) fail 'current source root must be absolute' ;; esac
    CURRENT_SOURCE=$(CDPATH='' cd -P -- "$CURRENT_SOURCE_ARG" && pwd -P) || fail "current source root is not a directory: $CURRENT_SOURCE_ARG"
fi
for source_root in "$PROJECT_ROOT" "$CURRENT_SOURCE"; do
    [ -f "$source_root/Package.swift" ] && [ -d "$source_root/Sources/HalcyonPlatform/Sweep" ] && \
        [ -d "$source_root/Sources/HalcyonCore/Sweep" ] || fail "not a Halcyon source root: $source_root"
done
printf 'matrix=5_pairs_per_shape shape_filter=%s uptime=' "$SHAPE_FILTER"
/usr/bin/uptime
printf 'locked_run=1 uptime='; /usr/bin/uptime

BUILD_ROOT="$PROJECT_ROOT/.build"
[ ! -L "$BUILD_ROOT" ] || fail "refusing symlinked build root: $BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
[ -d "$BUILD_ROOT" ] || fail 'build root is not a directory'
BUILD_ROOT=$(CDPATH='' cd -P -- "$BUILD_ROOT" && pwd -P)
[ "$BUILD_ROOT" = "$PROJECT_ROOT/.build" ] || fail 'build root resolves outside the worktree'
BASE_WORK=
NEW_WORK=
cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    for candidate in "$BASE_WORK" "$NEW_WORK"; do
        [ -n "$candidate" ] || continue
        case "$candidate" in
            "$BUILD_ROOT"/sweep-delete-action-*)
                if [ -d "$candidate" ] && [ ! -L "$candidate" ] && [ "$(stat -f '%u' "$candidate")" = "$(id -u)" ]; then
                    rm -rf "$candidate"
                else
                    printf 'refused_workspace_cleanup=%s\n' "$candidate" >&2
                    status=1
                fi
                ;;
            *) printf 'refused_workspace_cleanup=%s\n' "$candidate" >&2; status=1 ;;
        esac
    done
    exit "$status"
}
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

make_work() {
    label=$1
    candidate=$(mktemp -d "$BUILD_ROOT/sweep-delete-action-$label.XXXXXX") || fail "cannot create $label work root"
    candidate=$(CDPATH='' cd -P -- "$candidate" && pwd -P) || fail "cannot resolve $label work root"
    case "$candidate" in "$BUILD_ROOT"/sweep-delete-action-*) ;; *) fail "$label workspace escapes .build" ;; esac
    [ "$(stat -f '%u' "$candidate")" = "$(id -u)" ] || fail "$label workspace is not user-owned"
    chmod 700 "$candidate"
    [ "$(stat -f '%Lp' "$candidate")" = 700 ] || fail "$label workspace is not private"
    printf '%s' "$candidate"
}
BASE_WORK=$(make_work base)
NEW_WORK=$(make_work new)
BASE_SOURCE="$BASE_WORK/baseline-source"
mkdir -m 700 "$BASE_SOURCE"
git -C "$PROJECT_ROOT" archive --format=tar "$BASELINE_COMMIT" | tar -xf - -C "$BASE_SOURCE"
[ -f "$BASE_SOURCE/Package.swift" ] || fail "could not extract baseline commit: $BASELINE_COMMIT"

compile_source() {
    label=$1
    source_root=$2
    work=$3
    if grep -q 'inspectParallelDirectRecount' "$source_root/Sources/HalcyonPlatform/Sweep/SweepFileActions.swift"; then
        parallel=1
    else
        parallel=0
    fi
    printf 'compile_begin label=%s source=%s parallel_recount=%s uptime=' "$label" "$source_root" "$parallel"
    /usr/bin/uptime
    PLATFORM_SWEEP="$work/platform-sweep"
    mkdir -m 700 "$PLATFORM_SWEEP"
    for source in "$source_root"/Sources/HalcyonPlatform/Sweep/*.swift; do
        [ "${source##*/}" = SweepFileActions.swift ] || cp "$source" "$PLATFORM_SWEEP/"
    done
    cp "$source_root/Sources/HalcyonPlatform/Sweep/SweepFileActions.swift" "$PLATFORM_SWEEP/SweepFileActions.swift"
    cat >> "$PLATFORM_SWEEP/SweepFileActions.swift" <<'SWIFT'

extension SweepFileActions {
    package static func benchmark(proxyTrash: URL) -> Self {
        Self(
            runningBundlePaths: [],
            supportsTrash: { _ in true },
            trashItem: { source in
                let destination = proxyTrash.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
                try FileManager.default.moveItem(at: source, to: destination)
                return destination
            }
        )
    }

    package static func benchmarkReadOnlyRecount(path: String) throws {
        let descriptor = open(path, sweepAbsoluteDirectoryFlags)
        guard descriptor >= 0 else { throw sweepErrno(errno) }
        defer { close(descriptor) }
        let actions = Self(runningBundlePaths: [], supportsTrash: { _ in false },
                           trashItem: { _ in throw SweepFailure.protectedLocation })
        let identity = try SweepIdentity.read(descriptor)
        let volume = try actions.readVolume(descriptor)
        let startUptime = ProcessInfo.processInfo.systemUptime
        let start = DispatchTime.now().uptimeNanoseconds
        #if SWEEP_BENCH_PARALLEL_RECOUNT
        if let inspected = try actions.inspectParallelDirectRecount(
            descriptor, identity: identity, path: path, policy: .init(), volume: volume, checkCancellation: {}) {
            let stop = DispatchTime.now().uptimeNanoseconds
            let elapsed = Double(stop - start) / 1_000_000
            let endUptime = ProcessInfo.processInfo.systemUptime
            print("stage=autodesk_prepareDirectDeletion_read_only recount=parallel start_uptime_s=\(startUptime) end_uptime_s=\(endUptime) elapsed_ms=\(elapsed) item_count=\(inspected.totals.itemCount) allocated_bytes=\(inspected.totals.usage.allocated) logical_bytes=\(inspected.totals.usage.logical) clean_called=false")
            return
        }
        #endif
        var totals = DeletionTotals()
        try totals.include(identity)
        let digest = try actions.inspectDirectTree(
            descriptor, name: "Autodesk", identity: identity, path: path, depth: 0, policy: .init(),
            volume: volume, links: .init(), manifest: nil, checkCancellation: {},
            count: { try totals.include($0) })
        let stop = DispatchTime.now().uptimeNanoseconds
        let elapsed = Double(stop - start) / 1_000_000
        let endUptime = ProcessInfo.processInfo.systemUptime
        print("stage=autodesk_prepareDirectDeletion_read_only recount=serial start_uptime_s=\(startUptime) end_uptime_s=\(endUptime) elapsed_ms=\(elapsed) item_count=\(totals.itemCount) allocated_bytes=\(totals.usage.allocated) logical_bytes=\(totals.usage.logical) digest=\(String(describing: digest)) clean_called=false")
    }
}
SWIFT

    cat > "$work/SweepDeleteCoreHooks.swift" <<'SWIFT'
import Foundation
import HalcyonPlatform

extension LiveSweepService {
    package static func benchmark(proxyTrash: URL) -> LiveSweepService {
        let platformActions = SweepFileActions.benchmark(proxyTrash: proxyTrash)
        let actions = SweepActionOperations(
            trash: { candidate, check in try platformActions.trash(candidate, checkCancellation: check) },
            prepareDirectDeletion: { candidates, check in
                try platformActions.prepareDirectDeletion(candidates, checkCancellation: check)
            },
            deleteImmediately: { plan, check, report in
                try platformActions.deleteImmediately(plan, checkCancellation: check, report: report)
            },
            undo: { record, check in try platformActions.undo(record, checkCancellation: check) }
        )
        return LiveSweepService(
            scan: { scope, progress in
                let scanner = await SweepScanner.live(indexStore: nil)
                return try await scanner.scanResolvingOwners(scope, deferIndexWrite: true, progress: progress)
            },
            actions: actions,
            now: { ContinuousClock().now },
            indexStore: nil
        )
    }
}
SWIFT

    MODULE_CACHE="$work/module-cache"
    mkdir -m 700 "$MODULE_CACHE"
    if [ "$parallel" -eq 1 ]; then
        xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
            -DSWEEP_BENCH_PARALLEL_RECOUNT -parse-as-library -module-cache-path "$MODULE_CACHE" \
            -module-name HalcyonPlatform -emit-module -emit-object \
            -emit-module-path "$work/HalcyonPlatform.swiftmodule" -o "$work/HalcyonPlatform.o" \
            "$PLATFORM_SWEEP"/*.swift \
            "$source_root/Sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift"
    else
        xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
            -parse-as-library -module-cache-path "$MODULE_CACHE" \
            -module-name HalcyonPlatform -emit-module -emit-object \
            -emit-module-path "$work/HalcyonPlatform.swiftmodule" -o "$work/HalcyonPlatform.o" \
            "$PLATFORM_SWEEP"/*.swift \
            "$source_root/Sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift"
    fi
    xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
        -parse-as-library -module-cache-path "$MODULE_CACHE" -I "$work" \
        -module-name HalcyonCore -emit-module -emit-object \
        -emit-module-path "$work/HalcyonCore.swiftmodule" -o "$work/HalcyonCore.o" \
        "$source_root"/Sources/HalcyonCore/Sweep/*.swift \
        "$source_root/Sources/HalcyonCore/App/ModuleServices.swift" \
        "$work/SweepDeleteCoreHooks.swift"
    xcrun --no-cache swiftc -O -swift-version 6 -package-name Halcyon -parse-as-library \
        -module-cache-path "$MODULE_CACHE" -I "$work" \
        "$SCRIPT_DIR/sweep-delete-action-benchmark.swift" \
        "$work/HalcyonCore.o" "$work/HalcyonPlatform.o" -o "$work/sweep-delete-action-benchmark"
    printf 'compile_finished label=%s parallel_recount=%s uptime=' "$label" "$parallel"
    /usr/bin/uptime
    if [ "$parallel" -eq 1 ]; then RECOUNT_MODE=parallel; else RECOUNT_MODE=serial; fi
}

compile_source baseline "$BASE_SOURCE" "$BASE_WORK"
BASE_RECOUNT=$RECOUNT_MODE
compile_source current "$CURRENT_SOURCE" "$NEW_WORK"
NEW_RECOUNT=$RECOUNT_MODE
printf 'builds=2 compile_once_per_source=1 baseline_commit=%s current_source=%s baseline_recount=%s current_recount=%s uptime=' \
    "$BASELINE_COMMIT" "$CURRENT_SOURCE" "$BASE_RECOUNT" "$NEW_RECOUNT"
/usr/bin/uptime

run_sample() {
    group=$1
    version=$2
    work=$3
    recount=$4
    shape=$5
    repetition=$6
    printf 'sample_begin group=%s shape=%s repetition=%s version=%s phase=combined uptime=' \
        "$group" "$shape" "$repetition" "$version"
    /usr/bin/uptime
    SWEEP_BENCH_RECOUNT_MODE="$recount" "$work/sweep-delete-action-benchmark" \
        "$work" "$shape" combined --wide-items 235070 --multi-roots 512 --files-per-root 5 --deep-levels 94
    printf 'sample_end group=%s shape=%s repetition=%s version=%s uptime=' \
        "$group" "$shape" "$repetition" "$version"
    /usr/bin/uptime
}

GROUP_INDEX=0
run_shape() {
    shape=$1
    for repetition in 1 2 3 4 5; do
        GROUP_INDEX=$((GROUP_INDEX + 1))
        if [ $((GROUP_INDEX % 2)) -eq 1 ]; then
            run_sample "$GROUP_INDEX" baseline "$BASE_WORK" "$BASE_RECOUNT" "$shape" "$repetition"
            run_sample "$GROUP_INDEX" current "$NEW_WORK" "$NEW_RECOUNT" "$shape" "$repetition"
        else
            run_sample "$GROUP_INDEX" current "$NEW_WORK" "$NEW_RECOUNT" "$shape" "$repetition"
            run_sample "$GROUP_INDEX" baseline "$BASE_WORK" "$BASE_RECOUNT" "$shape" "$repetition"
        fi
    done
}

if [ "$SHAPE_FILTER" = all ]; then
    run_shape multi
    run_shape deep
    run_shape wide
else
    run_shape "$SHAPE_FILTER"
fi
