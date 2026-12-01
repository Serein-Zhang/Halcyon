#!/bin/sh
set -eu

fail() {
    printf 'sweep-delete-action-benchmark: %s\n' "$1" >&2
    exit 1
}

usage() {
    printf '%s\n' \
        'Usage: sh Scripts/bench/sweep-delete-action-benchmark.sh [--baseline COMMIT | --source-root DIR]' \
        '       [--diagnose-autodesk [PATH]] --shape wide|multi|deep --phase prepare|trash-undo|direct-clean|combined|all' \
        '       [--wide-items N] [--multi-roots N] [--files-per-root N] [--deep-levels N]' \
        'Fixture defaults: wide=235070 total entries, multi=512 roots × 5 files, deep=94 descendant directories.' \
        'All fixtures are private and local-APFS-only; injected trash movement never uses system Trash.' >&2
    exit 64
}

SCRIPT_PATH=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)/$(basename -- "$0")
LOCK=/tmp/halcyon-perf/bench.lock
LOG_ROOT=/tmp/halcyon-perf/action

if [ "$#" -ge 2 ] && [ "$1" = --_locked-token ] && [ -n "${SWEEP_DELETE_ACTION_LOCK_TOKEN:-}" ] && [ "$2" = "$SWEEP_DELETE_ACTION_LOCK_TOKEN" ]; then
    shift 2
else
    mkdir -p "$LOG_ROOT"
    LOG_ROOT=$(CDPATH='' cd -P -- "$LOG_ROOT" && pwd -P)
    STAMP=$(date '+%Y%m%dT%H%M%S')
    LOG="$LOG_ROOT/sweep-delete-action-$STAMP-$$.log"
    {
        printf 'command='
        printf '%s ' "$SCRIPT_PATH" "$@"
        printf '\n'
        printf 'host='; sw_vers -productVersion; uname -m
        printf 'uptime_before_lock='; /usr/bin/uptime
    } > "$LOG"
    TOKEN=$(uuidgen) || fail 'cannot create per-run lock token'
    set +e
    lockf -k "$LOCK" env SWEEP_DELETE_ACTION_LOCK_TOKEN="$TOKEN" "$SCRIPT_PATH" --_locked-token "$TOKEN" "$@" >> "$LOG" 2>&1
    status=$?
    set -e
    {
        printf 'uptime_after_lock='; /usr/bin/uptime
        printf 'exit_status=%s\n' "$status"
    } >> "$LOG"
    printf 'sweep-delete-action-benchmark: raw_log=%s\n' "$LOG" >&2
    cat "$LOG"
    exit "$status"
fi

[ "$#" -gt 0 ] || usage
BASELINE_COMMIT=
SOURCE_ROOT=
DIAGNOSE=0
AUTODESK_ROOT=${HOME:?}/Library/Application\ Support/Autodesk
SHAPE=
PHASE=
WIDE_ITEMS=235070
MULTI_ROOTS=512
FILES_PER_ROOT=5
DEEP_LEVELS=94
while [ "$#" -gt 0 ]; do
    case "$1" in
        --baseline)
            [ "$#" -ge 2 ] || usage
            [ -z "$SOURCE_ROOT" ] || fail 'use only one of --baseline and --source-root'
            BASELINE_COMMIT=$2
            shift 2
            ;;
        --source-root)
            [ "$#" -ge 2 ] || usage
            [ -z "$BASELINE_COMMIT" ] || fail 'use only one of --baseline and --source-root'
            SOURCE_ROOT=$2
            shift 2
            ;;
        --diagnose-autodesk)
            DIAGNOSE=1
            if [ "$#" -ge 2 ] && [ "${2#--}" = "$2" ]; then
                AUTODESK_ROOT=$2
                shift 2
            else
                shift
            fi
            ;;
        --shape)
            [ "$#" -ge 2 ] || usage
            SHAPE=$2
            shift 2
            ;;
        --phase)
            [ "$#" -ge 2 ] || usage
            PHASE=$2
            shift 2
            ;;
        --wide-items)
            [ "$#" -ge 2 ] || usage
            WIDE_ITEMS=$2
            shift 2
            ;;
        --multi-roots)
            [ "$#" -ge 2 ] || usage
            MULTI_ROOTS=$2
            shift 2
            ;;
        --files-per-root)
            [ "$#" -ge 2 ] || usage
            FILES_PER_ROOT=$2
            shift 2
            ;;
        --deep-levels)
            [ "$#" -ge 2 ] || usage
            DEEP_LEVELS=$2
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            fail "unknown argument: $1"
            ;;
    esac
done

case "$SHAPE" in wide|multi|deep) ;; *) fail '--shape must be wide, multi, or deep' ;; esac
case "$PHASE" in prepare|trash-undo|direct-clean|combined|all) ;; *) fail '--phase must be prepare, trash-undo, direct-clean, combined, or all' ;; esac
for value in "$WIDE_ITEMS" "$MULTI_ROOTS" "$FILES_PER_ROOT" "$DEEP_LEVELS"; do
    case "$value" in ''|*[!0-9]*) fail 'fixture sizes must be positive decimal integers' ;; esac
    [ "$value" -gt 0 ] || fail 'fixture sizes must be positive decimal integers'
done
if [ -n "$BASELINE_COMMIT" ]; then
    case "$BASELINE_COMMIT" in *[!0123456789abcdefABCDEF]*|'') fail '--baseline must be a hexadecimal commit id' ;; esac
fi
if [ "$DIAGNOSE" -eq 0 ]; then AUTODESK_ROOT=; fi

printf 'locked_run=1 uptime='; /usr/bin/uptime
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$SCRIPT_PATH")" && pwd -P)
PROJECT_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
BUILD_ROOT="$PROJECT_ROOT/.build"
[ ! -L "$BUILD_ROOT" ] || fail "refusing symlinked build root: $BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
[ -d "$BUILD_ROOT" ] || fail 'build root is not a directory'
BUILD_ROOT=$(CDPATH='' cd -P -- "$BUILD_ROOT" && pwd -P)
[ "$BUILD_ROOT" = "$PROJECT_ROOT/.build" ] || fail 'build root resolves outside the worktree'
WORK=$(mktemp -d "$BUILD_ROOT/sweep-delete-action.XXXXXX") || fail 'cannot create private build root'
WORK=$(CDPATH='' cd -P -- "$WORK" && pwd -P) || fail 'cannot resolve private build root'
case "$WORK" in "$BUILD_ROOT"/sweep-delete-action.*) ;; *) fail "private workspace escapes .build: $WORK" ;; esac
[ "$(stat -f '%u' "$WORK")" = "$(id -u)" ] || fail 'private workspace is not owned by the current user'
chmod 700 "$WORK"
[ "$(stat -f '%Lp' "$WORK")" = 700 ] || fail 'private workspace permissions are not 0700'

cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    case "${WORK:-}" in
        "$BUILD_ROOT"/sweep-delete-action.*)
            if [ -d "$WORK" ] && [ ! -L "$WORK" ] && [ "$(stat -f '%u' "$WORK")" = "$(id -u)" ]; then
                rm -rf "$WORK"
            else
                printf 'refused_workspace_cleanup=%s\n' "$WORK" >&2
                status=1
            fi
            ;;
        *) printf 'refused_workspace_cleanup=%s\n' "${WORK:-unset}" >&2; status=1 ;;
    esac
    exit "$status"
}
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [ -n "$BASELINE_COMMIT" ]; then
    SOURCE_ROOT="$WORK/baseline-source"
    mkdir -m 700 "$SOURCE_ROOT"
    git -C "$PROJECT_ROOT" archive --format=tar "$BASELINE_COMMIT" | tar -xf - -C "$SOURCE_ROOT"
elif [ -z "$SOURCE_ROOT" ]; then
    SOURCE_ROOT=$PROJECT_ROOT
else
    case "$SOURCE_ROOT" in /*) ;; *) fail '--source-root must be an absolute path' ;; esac
    SOURCE_ROOT=$(CDPATH='' cd -P -- "$SOURCE_ROOT" && pwd -P) || fail "source root is not a directory: $SOURCE_ROOT"
fi
[ -f "$SOURCE_ROOT/Package.swift" ] && [ -d "$SOURCE_ROOT/Sources/HalcyonPlatform/Sweep" ] && \
    [ -d "$SOURCE_ROOT/Sources/HalcyonCore/Sweep" ] || fail "invalid Halcyon source root: $SOURCE_ROOT"

PARALLEL_RECOUNT=0
if grep -q 'inspectParallelDirectRecount' "$SOURCE_ROOT/Sources/HalcyonPlatform/Sweep/SweepFileActions.swift"; then
    PARALLEL_RECOUNT=1
    export SWEEP_BENCH_RECOUNT_MODE=parallel
else
    export SWEEP_BENCH_RECOUNT_MODE=serial
fi
printf 'source_root=%s baseline_commit=%s recount_mode=%s\n' "$SOURCE_ROOT" "${BASELINE_COMMIT:-working-tree}" "$SWEEP_BENCH_RECOUNT_MODE"
xcrun --no-cache swiftc --version

PLATFORM_SWEEP="$WORK/platform-sweep"
mkdir -m 700 "$PLATFORM_SWEEP"
for source in "$SOURCE_ROOT"/Sources/HalcyonPlatform/Sweep/*.swift; do
    [ "${source##*/}" = SweepFileActions.swift ] || cp "$source" "$PLATFORM_SWEEP/"
done
cp "$SOURCE_ROOT/Sources/HalcyonPlatform/Sweep/SweepFileActions.swift" "$PLATFORM_SWEEP/SweepFileActions.swift"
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
        let start = DispatchTime.now().uptimeNanoseconds
        #if SWEEP_BENCH_PARALLEL_RECOUNT
        if let inspected = try actions.inspectParallelDirectRecount(
            descriptor, identity: identity, path: path, policy: .init(), volume: volume, checkCancellation: {}) {
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            print("stage=autodesk_prepareDirectDeletion_read_only recount=parallel elapsed_ms=\(Double(elapsed) / 1_000_000) item_count=\(inspected.totals.itemCount) allocated_bytes=\(inspected.totals.usage.allocated) logical_bytes=\(inspected.totals.usage.logical) clean_called=false")
            return
        }
        #endif
        var totals = DeletionTotals()
        try totals.include(identity)
        let digest = try actions.inspectDirectTree(
            descriptor, name: "Autodesk", identity: identity, path: path, depth: 0, policy: .init(),
            volume: volume, links: .init(), manifest: nil, checkCancellation: {},
            count: { try totals.include($0) })
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        print("stage=autodesk_prepareDirectDeletion_read_only recount=serial elapsed_ms=\(Double(elapsed) / 1_000_000) item_count=\(totals.itemCount) allocated_bytes=\(totals.usage.allocated) logical_bytes=\(totals.usage.logical) digest=\(String(describing: digest)) clean_called=false")
    }
}
SWIFT

cat > "$WORK/SweepDeleteCoreHooks.swift" <<'SWIFT'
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

MODULE_CACHE="$WORK/module-cache"
mkdir -m 700 "$MODULE_CACHE"
if [ "$PARALLEL_RECOUNT" -eq 1 ]; then
    xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
        -DSWEEP_BENCH_PARALLEL_RECOUNT -parse-as-library -module-cache-path "$MODULE_CACHE" \
        -module-name HalcyonPlatform -emit-module -emit-object \
        -emit-module-path "$WORK/HalcyonPlatform.swiftmodule" -o "$WORK/HalcyonPlatform.o" \
        "$PLATFORM_SWEEP"/*.swift \
        "$SOURCE_ROOT/Sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift"
else
    xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
        -parse-as-library -module-cache-path "$MODULE_CACHE" \
        -module-name HalcyonPlatform -emit-module -emit-object \
        -emit-module-path "$WORK/HalcyonPlatform.swiftmodule" -o "$WORK/HalcyonPlatform.o" \
        "$PLATFORM_SWEEP"/*.swift \
        "$SOURCE_ROOT/Sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift"
fi
xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
    -parse-as-library -module-cache-path "$MODULE_CACHE" -I "$WORK" \
    -module-name HalcyonCore -emit-module -emit-object \
    -emit-module-path "$WORK/HalcyonCore.swiftmodule" -o "$WORK/HalcyonCore.o" \
    "$SOURCE_ROOT"/Sources/HalcyonCore/Sweep/*.swift \
    "$SOURCE_ROOT/Sources/HalcyonCore/App/ModuleServices.swift" \
    "$WORK/SweepDeleteCoreHooks.swift"
xcrun --no-cache swiftc -O -swift-version 6 -package-name Halcyon -parse-as-library \
    -module-cache-path "$MODULE_CACHE" -I "$WORK" \
    "$SCRIPT_DIR/sweep-delete-action-benchmark.swift" \
    "$WORK/HalcyonCore.o" "$WORK/HalcyonPlatform.o" -o "$WORK/sweep-delete-action-benchmark"

set -- "$WORK" "$SHAPE" "$PHASE"
if [ "$DIAGNOSE" -eq 1 ]; then set -- "$@" --diagnose-autodesk "$AUTODESK_ROOT"; fi
set -- "$@" --wide-items "$WIDE_ITEMS" --multi-roots "$MULTI_ROOTS" \
    --files-per-root "$FILES_PER_ROOT" --deep-levels "$DEEP_LEVELS"
"$WORK/sweep-delete-action-benchmark" "$@"
