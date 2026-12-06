#!/bin/sh
set -eu
export LC_ALL=C

fail() {
    printf 'sweep-scan-benchmark: %s\n' "$1" >&2
    exit 1
}

usage() {
    # shellcheck disable=SC2016 # The help names the caller's TMPDIR literally.
    printf '%s\n' '
usage:
  sweep-scan-benchmark.sh compile [--baseline|--index|--reuse-index] SOURCE_DIR [SCOPE ...]
  sweep-scan-benchmark.sh service-compile [--sources SOURCES_DIR] [SCOPE ...]
  sweep-scan-benchmark.sh service OUTPUT SCOPE [plain|cold|warm] [4|16|32]
  sweep-scan-benchmark.sh parallel-compile [SCOPE ...]
  sweep-scan-benchmark.sh parallel OUTPUT SCOPE WORKERS
  sweep-scan-benchmark.sh scan OUTPUT SCOPE [plain|cold|warm]
  sweep-scan-benchmark.sh fts OUTPUT SCOPE [default|nostat]
  sweep-scan-benchmark.sh du OUTPUT SCOPE [allocated|apparent]
  sweep-scan-benchmark.sh compare OUTPUT BASELINE.jsonl PRODUCT.jsonl
  sweep-scan-benchmark.sh cleanup OUTPUT
sweep-startup-baseline.sh runs the full-volume cold/warm series and UI data-layer
measurements. Set SWEEP_BENCH_REPEATS to 3 or more (default: 3).

compile prints a private OUTPUT under $TMPDIR on the internal startup Data
volume. Reuse it for separate cold/warm processes; OS caches are not flushed.
The default / --reuse-index builds the selected scanner; --baseline builds an
older scanner without an index, and --index builds the legacy synchronous index.
The parallel commands build and run the independent read-only traversal prototype.
Use 1, 2, 4, 8, 12 or 15 workers to reproduce the thread curve.

SCOPE is a directory, --startup-volume (Data only), or --startup-group (the
sealed System snapshot then Data, measured as distinct physical trees).
fts runs raw FTS_PHYSICAL | FTS_XDEV (default stats each entry; nostat omits
those attributes). du runs /usr/bin/du with -x and byte output; allocated is
the default and apparent reports logical size. The benchmark workspace is
deliberately visible to startup-volume scans; no files or index writes are
filtered. Index persistence wait is reported separately.
service-compile uses swiftc -O to build the production Sweep platform and
service sources and their shared capability types, with no dependency fetch.
--sources overrides the source root for an independent baseline checkout.
service consumes the real LiveSweepService event stream; cold/warm use only
private indexes in OUTPUT. Its folder scopes must be on startup Data.
Set SWEEP_BENCH_NODE_SNAPSHOT=1 for scan ... plain to write an optional JSONL
Set SWEEP_BENCH_UI_DATA=1 with service plain --startup-group to measure the
actual SweepGrouping computation, selected-node basket updates, and a deep
directory expansion from the completed full-volume scan result.
node snapshot in OUTPUT after the measured walk. compare reads two such files,
compares real paths keyed by physical-volume ID, and reports live count/size
changes without treating added or removed paths as parse failures.
The alternating entry is sweep-scan-alternating-benchmark.sh.

cleanup accepts only a private workspace created by compile, directly under
the current $TMPDIR, on startup Data. It removes only that workspace.
' >&2
    exit 1
}


resolve_directory() {
    # The sentinel preserves trailing newlines in paths across command substitution.
    physical=$(CDPATH='' cd -P -- "$1" && pwd -P && printf .) || fail "not a directory: $1"
    physical=${physical%??}
}

plist_value() {
    printf '%s\n' "$1" | plutil -extract "$2" raw -o - -
}

require_data_directory() {
    # st_dev alone is not sufficient: the sealed System snapshot can share it.
    mount_source=$(/bin/df -P "$1" | awk -v path="$DATA" 'NR == 2 && $6 == path { print $1 }')
    [ "$mount_source" = "/dev/$data_disk" ] || fail "refusing writes outside the internal startup Data volume: $1"
}

require_startup_group() {
    message='--startup-group unsupported: cannot verify the local sealed startup System snapshot and matching Data volume'
    system_info=$(/usr/sbin/diskutil info -plist /) || fail "$message"
    container=$(plist_value "$data_info" APFSContainerReference) || fail "$message"
    group=$(plist_value "$data_info" APFSVolumeGroupID) || fail "$message"
    snapshot=$(plist_value "$system_info" APFSSnapshotUUID) || fail "$message"
    system_disk=$(plist_value "$system_info" DeviceIdentifier) || fail "$message"
    [ -n "$container" ] && [ -n "$group" ] && [ -n "$snapshot" ] && [ -n "$system_disk" ] &&
        [ "$(plist_value "$system_info" MountPoint)" = / ] &&
        [ "$(plist_value "$system_info" Internal)" = true ] &&
        [ "$(plist_value "$system_info" APFSSnapshot)" = true ] &&
        [ "$(plist_value "$system_info" APFSContainerReference)" = "$container" ] &&
        [ "$(plist_value "$system_info" APFSVolumeGroupID)" = "$group" ] ||
        fail "$message"
    # "Sealed" in the plist describes the backing volume, not the mounted
    # snapshot. Match that snapshot's UUID, device and mount before reading its seal.
    volumes=$(/usr/sbin/diskutil apfs list "$container") || fail "$message"
    printf '%s\n' "$volumes" | awk -v uuid="$snapshot" -v disk="$system_disk" -v data="$data_disk" '
        /APFS Volume Disk \(Role\):/ {
            if ($(NF-1) == data && $NF == "(Data)") data_found = 1
            is_system = ($NF == "(System)")
            matched = device = root = 0
        }
        /Snapshot:/ && is_system {
            matched = (tolower($NF) == tolower(uuid))
            device = root = 0
        }
        /Snapshot Disk:/ && matched { device = ($NF == disk) }
        /Snapshot Mount Point:/ && matched { root = ($NF == "/") }
        /Snapshot Sealed:/ && matched && device && root && $NF == "Yes" { sealed = 1 }
        END { exit !(data_found && sealed) }
    ' || fail "$message"
}

contains_directory() (
    # Match existing objects as well as lexical ancestors (case aliases/firmlinks).
    target=$(/usr/bin/stat -f '%d:%i' "$1") || return 2
    ancestor=$2
    while :; do
        observed=$(/usr/bin/stat -f '%d:%i' "$ancestor") || return 2
        [ "$observed" != "$target" ] || return 0
        [ "$ancestor" != / ] || return 1
        ancestor=${ancestor%/*}
        ancestor=${ancestor:-/}
    done
)

resolve_scope() {
    scope=$1
    system_disk=-
    case "$scope" in
        --startup-volume) directory=$DATA ;;
        --startup-group) require_startup_group; directory=$DATA ;;
        *)
            scope=folder
            resolve_directory "$1"
            directory=$physical
            scope_identity=$(/usr/bin/stat -f '%d:%i' "$directory") || fail "cannot identify scan folder: $directory"
            data_identity=$(/usr/bin/stat -f '%d:%i' "$DATA") || fail 'cannot identify the physical startup Data root'
            [ "$scope_identity" != "$data_identity" ] ||
                fail 'select --startup-volume for the physical startup Data root'
            ;;
    esac
}

require_outside_scope() {
    [ "$scope" = folder ] || return 0
    if contains_directory "$directory" "$1"; then
        fail "output is within the measured folder: $directory"
    else
        [ "$?" -eq 1 ] || fail 'cannot verify output separation'
    fi
}

compile() {
    if [ "$command" = service-compile ]; then
        sources=${SERVICE_SOURCES:-$(CDPATH='' cd -P -- "$SCRIPT_DIR/../../Sources" && pwd -P)}
        xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
            -parse-as-library -module-cache-path "$WORK/module-cache" \
            -module-name HalcyonPlatform -emit-module -emit-object \
            -emit-module-path "$WORK/HalcyonPlatform.swiftmodule" -o "$WORK/HalcyonPlatform.o" \
            "$sources"/HalcyonPlatform/Sweep/*.swift \
            "$sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift" || return
        xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
            -parse-as-library -module-cache-path "$WORK/module-cache" -I "$WORK" \
            -module-name HalcyonCore -emit-module -emit-object \
            -emit-module-path "$WORK/HalcyonCore.swiftmodule" -o "$WORK/HalcyonCore.o" \
            "$sources"/HalcyonCore/Sweep/*.swift "$sources/HalcyonCore/App/ModuleServices.swift" || return
        set --
        if [ "${SWEEP_BENCH_HAS_SCAN_STAGE:-0}" = 1 ]; then set -- "$@" -DSWEEP_BENCH_HAS_SCAN_STAGE; fi
        if [ "${SWEEP_BENCH_JOURNAL_DIAGNOSTICS:-0}" = 1 ]; then set -- "$@" -DSWEEP_BENCH_JOURNAL_DIAGNOSTICS; fi
        if [ "${SWEEP_BENCH_LEGACY_CLEANUP_ADVISOR:-0}" = 1 ]; then set -- "$@" -DSWEEP_BENCH_LEGACY_CLEANUP_ADVISOR; fi
        xcrun --no-cache swiftc -O -swift-version 6 -package-name Halcyon -parse-as-library \
            -module-cache-path "$WORK/module-cache" -I "$WORK" "$@" \
            "$SCRIPT_DIR/sweep-service-benchmark.swift" \
            "$sources/HalcyonApp/Features/Sweep/SweepGrouping.swift" \
            "$WORK/HalcyonCore.o" "$WORK/HalcyonPlatform.o" -o "$BINARY"
        return
    fi
    if [ "$command" = parallel-compile ]; then
        set --
        if [ "${SWEEP_BENCH_SYSCALL_DIAGNOSTICS:-0}" = 1 ]; then set -- -DSWEEP_BENCH_SYSCALL_DIAGNOSTICS; fi
        xcrun --no-cache swiftc -O -whole-module-optimization "$@" \
            -module-cache-path "$WORK/module-cache" \
            "$SCRIPT_DIR/sweep-parallel-prototype.swift" -o "$BINARY"
        return
    fi
    case "$api" in
        baseline) set -- ;;
        legacy-index) set -- -DSWEEP_SCAN_INDEX ;;
        current) set -- -DSWEEP_SCAN_INDEX -DSWEEP_BENCH_REUSE_INDEX ;;
    esac
    printf 'build_api=%s macOS=%s arch=%s source=%s output=%s\n' \
        "$api" "$(sw_vers -productVersion)" "$(uname -m)" "$SOURCE" "$WORK"
    xcrun --no-cache swiftc --version || return
    xcrun --no-cache swiftc -O -whole-module-optimization -package-name Halcyon "$@" \
        -module-cache-path "$WORK/module-cache" \
        "$SOURCE"/*.swift "$SCRIPT_DIR/sweep-scan-benchmark.swift" -o "$BINARY"
}

command=${1:-}
case "$command" in
    compare|service-compile|service|compile|parallel-compile|scan|parallel|fts|du|cleanup) shift ;;
    *) usage ;;
esac

DATA=/System/Volumes/Data
data_info=$(/usr/sbin/diskutil info -plist "$DATA") ||
    fail 'unsupported: cannot identify the startup Data volume'
data_disk=$(plist_value "$data_info" DeviceIdentifier) ||
    fail 'unsupported: no startup Data device identifier'
[ -n "$data_disk" ] &&
    [ "$(plist_value "$data_info" MountPoint)" = "$DATA" ] &&
    [ "$(plist_value "$data_info" FilesystemType)" = apfs ] &&
    [ "$(plist_value "$data_info" APFSSnapshot)" = false ] &&
    [ "$(plist_value "$data_info" Internal)" = true ] ||
    fail 'unsupported: output requires an internal APFS startup Data volume'
[ -n "${TMPDIR:-}" ] || fail 'TMPDIR must point to an existing directory on startup Data'
resolve_directory "$TMPDIR"
TEMP_ROOT=$physical
require_data_directory "$TEMP_ROOT"
umask 077

if [ "$command" = compile ] || [ "$command" = service-compile ] || [ "$command" = parallel-compile ]; then
    SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
    SERVICE_SOURCES=
    if [ "$command" = service-compile ] && [ "${1:-}" = --sources ]; then
        [ "$#" -ge 2 ] || usage
        resolve_directory "$2"
        SERVICE_SOURCES=$physical
        shift 2
    fi
    if [ "$command" = compile ]; then
        case "${1:-}" in
            --baseline) api=baseline; shift ;;
            --index) api=legacy-index; shift ;;
            --reuse-index) api=current; shift ;;
            *) api=current ;;
        esac
        [ "$#" -ge 1 ] || usage
        resolve_directory "$1"
        SOURCE=$physical
        shift
    fi
    for requested do
        resolve_scope "$requested"
        if [ "$command" = service-compile ] && [ "$scope" = folder ]; then
            require_data_directory "$directory"
        fi
        require_outside_scope "$TEMP_ROOT"
    done
    WORK=$(mktemp -d "${TEMP_ROOT%/}/sweep-scan-bench.XXXXXX") || fail 'cannot create private output'
    OWNER_MARKER="$WORK/.sweep-scan-bench-owner"
    if ! printf 'sweep-scan-benchmark-v1:%s.' "$WORK" >"$OWNER_MARKER"; then
        rmdir "$WORK" 2>/dev/null || :
        fail 'cannot mark private output'
    fi
else
    if [ "$command" = cleanup ]; then
        [ "$#" -eq 1 ] || usage
    elif [ "$command" = compare ]; then
        [ "$#" -eq 3 ] || usage
    elif [ "$command" = service ]; then
        [ "$#" -ge 2 ] && [ "$#" -le 4 ] || usage
    else
        [ "$#" -ge 2 ] && [ "$#" -le 3 ] || usage
    fi
    [ ! -L "$1" ] || fail "refusing symlinked output directory: $1"
    resolve_directory "$1"
    WORK=$physical
    [ "${WORK%/*}" = "${TEMP_ROOT%/}" ] || fail 'OUTPUT must be directly under the original TMPDIR'
    case "${WORK##*/}" in
        sweep-scan-bench.??????) ;;
        *) fail 'OUTPUT must be a private run directory created by compile' ;;
    esac
    if [ "$command" != cleanup ] && [ "$command" != compare ]; then
        resolve_scope "$2"
        if [ "$command" = service ] && [ "$scope" = folder ]; then
            require_data_directory "$directory"
        fi
        require_outside_scope "$WORK"
        if [ "$scope" = folder ]; then
            if contains_directory "$WORK" "$directory"; then
                fail "measured folder is within the benchmark output: $directory"
            else
                [ "$?" -eq 1 ] || fail 'cannot verify output separation'
            fi
        fi
    fi
    OWNER_MARKER="$WORK/.sweep-scan-bench-owner"
fi

require_data_directory "$WORK"
[ "$(stat -f '%OLp:%OMp:%u' "$WORK")" = "700:0:$(id -u)" ] ||
    fail "output must be owned by you with mode 700: $WORK"
if [ "$command" != compile ]; then
    [ ! -L "$OWNER_MARKER" ] && [ -f "$OWNER_MARKER" ] ||
        fail "OUTPUT is not a benchmark workspace created by this script: $WORK"
    [ "$(stat -f '%OLp:%OMp:%u' "$OWNER_MARKER")" = "600:0:$(id -u)" ] ||
        fail "invalid private workspace marker: $OWNER_MARKER"
    owner_contents=$(cat -- "$OWNER_MARKER") || fail 'cannot read private workspace marker'
    [ "$owner_contents" = "sweep-scan-benchmark-v1:$WORK." ] ||
        fail "OUTPUT marker does not match this workspace: $WORK"
    if [ "$command" = cleanup ]; then
        rm -rf -- "$WORK"
        printf 'cleaned=%s\n' "$WORK"
        exit 0
    fi
fi
export TMPDIR="$WORK" SQLITE_TMPDIR="$WORK" TMP="$WORK" TEMP="$WORK"
export CLANG_MODULE_CACHE_PATH="$WORK/module-cache" SWIFT_MODULE_CACHE_PATH="$WORK/module-cache"
case "$command" in
    parallel|parallel-compile) BINARY="$WORK/sweep-parallel-prototype" ;;
    service|service-compile) BINARY="$WORK/sweep-service-benchmark" ;;
    *) BINARY="$WORK/sweep-scan-benchmark" ;;
esac
if [ "$command" = compare ]; then
    caller_directory=$(pwd -P)
    case "$2" in /*) compare_baseline=$2 ;; *) compare_baseline=$caller_directory/$2 ;; esac
    case "$3" in /*) compare_product=$3 ;; *) compare_product=$caller_directory/$3 ;; esac
fi
cd -- "$WORK"


if [ "$command" = compile ] || [ "$command" = service-compile ] || [ "$command" = parallel-compile ]; then
    if ! compile >"$WORK/compile.log" 2>&1; then
        cat -- "$WORK/compile.log" >&2
        rm -rf -- "$WORK"
        fail 'compile failed (private workspace removed)'
    fi
    printf '%s\n' "$WORK"
    exit 0
fi

[ ! -L "$BINARY" ] && [ -f "$BINARY" ] && [ -x "$BINARY" ] ||
    fail "no benchmark binary; run compile first: $BINARY"
case "$command:${3-}" in
    scan:) mode=plain ;;
    service:) mode=plain; busy_ms=16 ;;
    fts:) mode=default ;;
    du:) mode=allocated ;;
    scan:plain|scan:cold|scan:warm|service:plain|service:cold|service:warm|fts:default|fts:nostat|du:allocated|du:apparent) mode=$3 ;;
    parallel:*) [ -n "${3:-}" ] || usage; mode=$3 ;;
    compare:*) mode=compare ;;
    *) usage ;;
esac
if [ "$command" = service ]; then
    case "${4:-16}" in
        4|16|32) busy_ms=${4:-16} ;;
        *) usage ;;
    esac
fi
if [ "$command" = scan ] && [ "${SWEEP_BENCH_NODE_SNAPSHOT:-0}" = 1 ] && [ "$mode" != plain ]; then
    fail 'SWEEP_BENCH_NODE_SNAPSHOT=1 is supported only for scan plain'
fi

# Do not continuously mutate a captured log during a Data walk. Each result is
# small, and both successful and failed runs retain their diagnostics after exit.
status=0
if [ "$command" = compare ]; then
    result=$("$BINARY" compare "$compare_baseline" "$compare_product" 2>&1) || status=$?
elif [ "$command" = parallel ]; then
    if [ "$scope" = --startup-group ]; then
        set -- / "$directory"
    else
        set -- "$directory"
    fi
    result=$("$BINARY" "$mode" "$@" 2>&1) || status=$?
elif [ "$command" = service ]; then
    result=$("$BINARY" service "$scope" "$directory" "$mode" "$busy_ms" "$data_disk" "$system_disk" 2>&1) || status=$?
elif [ "$command" = scan ] && [ "${SWEEP_BENCH_NODE_SNAPSHOT:-0}" = 1 ]; then
    node_snapshot=$(mktemp "$WORK/node-snapshot.XXXXXX") || fail 'cannot create private node snapshot path'
    rm -- "$node_snapshot" || fail 'cannot prepare private node snapshot path'
    result=$(SWEEP_BENCH_NODE_SNAPSHOT=1 SWEEP_BENCH_NODE_SNAPSHOT_FILE="$node_snapshot" \
        "$BINARY" "$command" "$scope" "$directory" "$mode" "$data_disk" "$system_disk" 2>&1) || status=$?
    if [ "$status" -eq 0 ]; then
        result=$(printf '%s\nnode_snapshot=%s' "$result" "$node_snapshot")
    else
        rm -f -- "$node_snapshot"
    fi
else
    result=$("$BINARY" "$command" "$scope" "$directory" "$mode" "$data_disk" "$system_disk" 2>&1) || status=$?
fi
require_data_directory "$WORK"
log=$(mktemp "$WORK/$command.XXXXXX") || fail 'cannot create benchmark log'
printf '%s\n' "$result" >"$log"
printf '%s\n' "$result"
printf 'log=%s\n' "$log" >&2
exit "$status"
