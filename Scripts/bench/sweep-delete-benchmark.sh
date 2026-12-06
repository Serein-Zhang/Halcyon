#!/bin/sh
set -eu

usage() {
    printf 'Usage: sh Scripts/bench/sweep-delete-benchmark.sh [all|host-apfs|apfs|exfat|exfat-big|fat32|apfs-trash] [--quick]\n' >&2
    printf 'Compile-only: set SWEEP_BENCH_COMPILE_DIR=/absolute/path and pass --compile-only\n' >&2
    printf 'Prebuilt run: set SWEEP_BENCH_BINARY and SWEEP_BENCH_LIVE_TOOL to absolute executable paths\n' >&2
    printf 'Environment: SWEEP_BENCH_REPETITIONS, SWEEP_BENCH_SMALL_FILE_COUNT, SWEEP_BENCH_SMALL_FILE_BYTES, SWEEP_BENCH_SMALL_DIRECTORY_COUNT, SWEEP_BENCH_DEEP_LEVELS\n' >&2
    printf 'Optional: SWEEP_BENCH_SHAPE=small|large|mixed|deep, SWEEP_BENCH_METHODS=comma-separated method names\n' >&2
    printf 'Optional: SWEEP_BENCH_EXFAT_BLOCK_SIZE=4096|8192|16384|32768|65536 or SWEEP_BENCH_EXFAT_CLUSTER_SECTORS=256\n' >&2
    exit 64
}

fail() {
    printf 'sweep-delete-benchmark: %s\n' "$1" >&2
    exit 1
}

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/../.." && pwd -P)

SELECTOR=all
SELECTOR_SET=0
QUICK=0
COMPILE_ONLY=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --quick) QUICK=1 ;;
        --compile-only)
            [ "$COMPILE_ONLY" -eq 0 ] || usage
            COMPILE_ONLY=1
            ;;
        all|host-apfs|host|direct|exfat|exfat-big|apfs|apfs-trash|fat32|trash)
            [ "$SELECTOR_SET" -eq 0 ] || usage
            SELECTOR_SET=1
            case "$1" in
                host|direct) SELECTOR=host-apfs ;;
                trash) SELECTOR=apfs-trash ;;
                *) SELECTOR=$1 ;;
            esac
            ;;
        -h|--help) usage ;;
        *) usage ;;
    esac
    shift
done
COMPILE_DIR=${SWEEP_BENCH_COMPILE_DIR:-}
if [ "$COMPILE_ONLY" -eq 1 ]; then
    [ "$SELECTOR_SET" -eq 0 ] && [ "$QUICK" -eq 0 ] || usage
    case "$COMPILE_DIR" in /*) ;; *) fail 'SWEEP_BENCH_COMPILE_DIR must be an absolute path' ;; esac
else
    [ -z "$COMPILE_DIR" ] || fail 'SWEEP_BENCH_COMPILE_DIR requires --compile-only'
fi

if [ "$QUICK" -eq 1 ]; then
    DEFAULT_REPETITIONS=1
    DEFAULT_SMALL_FILE_COUNT=100
    DEFAULT_LARGE_FILE_MIB=1
    DEFAULT_SMALL_DIRECTORY_COUNT=10
    DEFAULT_DEEP_LEVELS=100
else
    DEFAULT_REPETITIONS=3
    DEFAULT_SMALL_FILE_COUNT=100000
    DEFAULT_LARGE_FILE_MIB=32
    DEFAULT_SMALL_DIRECTORY_COUNT=1000
    DEFAULT_DEEP_LEVELS=10000
fi
REPETITIONS=${SWEEP_BENCH_REPETITIONS:-$DEFAULT_REPETITIONS}
SMALL_FILE_COUNT=${SWEEP_BENCH_SMALL_FILE_COUNT:-$DEFAULT_SMALL_FILE_COUNT}
LARGE_FILE_MIB=${SWEEP_BENCH_LARGE_FILE_MIB:-$DEFAULT_LARGE_FILE_MIB}
SMALL_FILE_BYTES=${SWEEP_BENCH_SMALL_FILE_BYTES:-4096}
SMALL_DIRECTORY_COUNT=${SWEEP_BENCH_SMALL_DIRECTORY_COUNT:-$DEFAULT_SMALL_DIRECTORY_COUNT}
DEEP_LEVELS=${SWEEP_BENCH_DEEP_LEVELS:-$DEFAULT_DEEP_LEVELS}
EXFAT_BLOCK_SIZE=${SWEEP_BENCH_EXFAT_BLOCK_SIZE:-}
EXFAT_CLUSTER_SECTORS=${SWEEP_BENCH_EXFAT_CLUSTER_SECTORS:-}
if [ "$SELECTOR" = exfat-big ] && [ -z "$EXFAT_CLUSTER_SECTORS" ]; then EXFAT_CLUSTER_SECTORS=256; fi
case "$EXFAT_BLOCK_SIZE" in
    ''|4096|8192|16384|32768|65536) ;;
    *) fail 'SWEEP_BENCH_EXFAT_BLOCK_SIZE must be a supported byte count' ;;
esac
case "$EXFAT_CLUSTER_SECTORS" in
    ''|1|2|4|8|16|32|64|128|256|512|1024|2048) ;;
    *) fail 'SWEEP_BENCH_EXFAT_CLUSTER_SECTORS must be a supported power of two from 1 through 2048' ;;
esac
[ -z "$EXFAT_BLOCK_SIZE" ] || [ -z "$EXFAT_CLUSTER_SECTORS" ] || fail 'set only one ExFAT block-size option'

positive_integer() {
    case "$2" in
        ''|*[!0-9]*) fail "$1 must be a positive integer" ;;
    esac
    case "$2" in
        *[1-9]*) ;;
        *) fail "$1 must be greater than zero" ;;
    esac
}
positive_integer SWEEP_BENCH_REPETITIONS "$REPETITIONS"
positive_integer SWEEP_BENCH_SMALL_FILE_COUNT "$SMALL_FILE_COUNT"
positive_integer SWEEP_BENCH_LARGE_FILE_MIB "$LARGE_FILE_MIB"
positive_integer SWEEP_BENCH_SMALL_FILE_BYTES "$SMALL_FILE_BYTES"
positive_integer SWEEP_BENCH_SMALL_DIRECTORY_COUNT "$SMALL_DIRECTORY_COUNT"
positive_integer SWEEP_BENCH_DEEP_LEVELS "$DEEP_LEVELS"
export SWEEP_BENCH_SMALL_FILE_COUNT="$SMALL_FILE_COUNT"
export SWEEP_BENCH_SMALL_FILE_BYTES="$SMALL_FILE_BYTES"
export SWEEP_BENCH_SMALL_DIRECTORY_COUNT="$SMALL_DIRECTORY_COUNT"
export SWEEP_BENCH_DEEP_LEVELS="$DEEP_LEVELS"

BUILD_ROOT="$ROOT/.build"
[ ! -L "$BUILD_ROOT" ] || fail "refusing symlinked private build root: $BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
[ -d "$BUILD_ROOT" ] || fail "private build root is not a directory: $BUILD_ROOT"
BUILD_ROOT=$(CDPATH='' cd -- "$BUILD_ROOT" && pwd -P)
[ "$BUILD_ROOT" = "$ROOT/.build" ] || fail "private build root resolves outside the worktree"

WORK=$(mktemp -d "$BUILD_ROOT/sweep-delete-benchmark.XXXXXX") || fail 'cannot create private work root'
WORK=$(CDPATH='' cd -- "$WORK" && pwd -P) || fail 'cannot resolve private work root'
case "$WORK" in
    "$BUILD_ROOT"/sweep-delete-benchmark.*) ;;
    *) fail "private work root is outside .build: $WORK" ;;
esac
[ "$(stat -f '%u' "$WORK")" = "$(id -u)" ] || fail 'private work root is not owned by the current user'
chmod 700 "$WORK"
[ "$(stat -f '%Lp' "$WORK")" = 700 ] || fail 'private work root permissions are not private'
export SWEEP_BENCH_PRIVATE_ROOT="$WORK"

EXFAT_MOUNT="$WORK/mnt-exfat"
APFS_MOUNT="$WORK/mnt-apfs"
FAT32_MOUNT="$WORK/mnt-fat32"
EXFAT_IMAGE="$WORK/exfat.sparseimage"
APFS_IMAGE="$WORK/apfs.sparseimage"
FAT32_IMAGE="$WORK/fat32.sparseimage"
EXFAT_ATTEMPTED=0
APFS_ATTEMPTED=0
FAT32_ATTEMPTED=0
KEEP_WORK=0

# diskutil needs a device or a mount point; df resolves an arbitrary fixture path.
disk_field() {
    device_for_path=$(/bin/df -P "$1" 2>/dev/null | awk 'NR == 2 { print $1 }')
    [ -n "$device_for_path" ] || return 1
    disk_info=$(diskutil info "$device_for_path" 2>/dev/null) || return 1
    printf '%s\n' "$disk_info" | awk -F: -v field="$2" '
        {
            key = $1
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
            if (key == field) {
                value = substr($0, index($0, ":") + 1)
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", value)
                print value
                exit
            }
        }'
}

mounted_at_private_point() {
    [ -e "$1" ] || return 1
    actual_mount=$(disk_field "$1" 'Mount Point') || return 2
    [ -n "$actual_mount" ] || return 2
    [ "$actual_mount" = "$1" ]
}

cleanup_mount() {
    label=$1
    mountpoint=$2
    attempted=$3
    [ "$attempted" -eq 1 ] || return 0

    if mounted_at_private_point "$mountpoint"; then
        device=$(disk_field "$mountpoint" 'Device Identifier') || device=
        if [ -z "$device" ]; then
            printf 'sweep-delete-benchmark: cannot identify mounted %s volume; preserving %s\n' "$label" "$WORK" >&2
            KEEP_WORK=1
            return 1
        fi
        if ! hdiutil detach "$device" >&2; then
            printf 'sweep-delete-benchmark: detach reported failure for %s (%s)\n' "$label" "$device" >&2
        fi
        if mounted_at_private_point "$mountpoint"; then
            printf 'sweep-delete-benchmark: %s remains mounted; preserving %s (no cross-volume removal)\n' "$label" "$WORK" >&2
            KEEP_WORK=1
            return 1
        else
            state=$?
            if [ "$state" -ne 1 ]; then
                printf 'sweep-delete-benchmark: cannot verify that %s is unmounted; preserving %s\n' "$label" "$WORK" >&2
                KEEP_WORK=1
                return 1
            fi
        fi
    else
        state=$?
        if [ "$state" -ne 1 ]; then
            printf 'sweep-delete-benchmark: cannot verify %s mount state; preserving %s\n' "$label" "$WORK" >&2
            KEEP_WORK=1
            return 1
        fi
    fi
    return 0
}

cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    cleanup_mount FAT32 "$FAT32_MOUNT" "$FAT32_ATTEMPTED" || :
    cleanup_mount APFS "$APFS_MOUNT" "$APFS_ATTEMPTED" || :
    cleanup_mount ExFAT "$EXFAT_MOUNT" "$EXFAT_ATTEMPTED" || :
    if [ "$KEEP_WORK" -eq 1 ]; then
        printf 'sweep-delete-benchmark: private data retained at %s because a mount could not be safely detached\n' "$WORK" >&2
        [ "$status" -ne 0 ] || status=1
    elif ! rm -rf "$WORK"; then
        printf 'sweep-delete-benchmark: could not remove private work root: %s\n' "$WORK" >&2
        [ "$status" -ne 0 ] || status=1
    fi
    exit "$status"
}
trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

verify_volume() {
    label=$1
    volume_path=$2
    fixture_parent=$3
    expected_fs=$4
    expected_mount=$5

    fs=$(disk_field "$volume_path" 'File System Personality') || fail "diskutil info failed for $label"
    volume_device=$(disk_field "$volume_path" 'Device Identifier') || fail "diskutil did not report a device for $label"
    volume_mount=$(disk_field "$volume_path" 'Mount Point') || fail "diskutil did not report a mount point for $label"
    fixture_device=$(disk_field "$fixture_parent" 'Device Identifier') || fail "diskutil info failed for $label fixture parent"
    fixture_mount=$(disk_field "$fixture_parent" 'Mount Point') || fail "diskutil did not report fixture mount point for $label"
    [ "$fs" = "$expected_fs" ] || fail "$label filesystem is $fs, expected $expected_fs"
    [ "$volume_device" = "$fixture_device" ] || fail "$label fixture parent is on a different device"
    [ "$volume_mount" = "$fixture_mount" ] || fail "$label fixture parent resolves to a different mounted volume"
    if [ "$expected_mount" != '-' ]; then
        [ "$volume_mount" = "$expected_mount" ] || fail "$label is not mounted at its private mount point"
    fi
    fixture_real=$(CDPATH='' cd -- "$fixture_parent" && pwd -P) || fail "cannot resolve $label fixture parent"
    [ "$fixture_real" = "$fixture_parent" ] || fail "$label fixture parent resolves outside its expected path"

    allocation_block_size=$(disk_field "$volume_path" 'Allocation Block Size') || allocation_block_size=unknown
    [ -n "$allocation_block_size" ] || allocation_block_size=unknown
    printf 'volume=%s filesystem=%s device=%s mount=%s allocation_block_size=%s fixture_parent=%s\n' \
        "$label" "$fs" "$volume_device" "$volume_mount" "$allocation_block_size" "$fixture_parent" >&2
}

print_environment() {
    printf 'sweep-delete-benchmark: macOS=%s arch=%s selector=%s repetitions=%s small_file_count=%s small_file_bytes=%s small_directories=%s deep_levels=%s large_file_mib=%s exfat_cluster_sectors=%s private_root=%s\n' \
        "$(sw_vers -productVersion)" "$(uname -m)" "$SELECTOR" "$REPETITIONS" "$SMALL_FILE_COUNT" "$SMALL_FILE_BYTES" "$SMALL_DIRECTORY_COUNT" "$DEEP_LEVELS" "$LARGE_FILE_MIB" "${EXFAT_CLUSTER_SECTORS:-default}" "$WORK" >&2
    xcrun swiftc --version >&2
}

make_image() {
    image=$1
    filesystem=$2
    volume_name=$3
    set --
    if [ "$filesystem" = ExFAT ] && [ -n "$EXFAT_CLUSTER_SECTORS" ]; then
        set -- -fsargs "-c $EXFAT_CLUSTER_SECTORS"
        allocation_unit=$(awk -v sectors="$EXFAT_CLUSTER_SECTORS" 'BEGIN { printf "%.0f", sectors * 512 }')
    elif [ "$filesystem" = ExFAT ] && [ -n "$EXFAT_BLOCK_SIZE" ]; then
        set -- -fsargs "-b $EXFAT_BLOCK_SIZE"
        allocation_unit=$EXFAT_BLOCK_SIZE
    elif [ "$filesystem" = ExFAT ]; then
        allocation_unit=65536
    else
        allocation_unit=4096
    fi
    image_size_mib=$(awk -v small="$SMALL_FILE_COUNT" -v large="$LARGE_FILE_MIB" \
        -v block="$allocation_unit" \
        'BEGIN { printf "%.0f", int((small * block * 2 + 1048575) / 1048576) + large * 4 + 512 }')
    hdiutil create -type SPARSE -size "${image_size_mib}m" -fs "$filesystem" -volname "$volume_name" "$@" "$image" >&2
}

attach_image() {
    image=$1
    mountpoint=$2
    mkdir -p "$mountpoint"
    case "$mountpoint/" in
        "$WORK"/*/) ;;
        *) fail "refusing mount point outside private root: $mountpoint" ;;
    esac
    hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mountpoint" "$image" >&2
}

run_benchmark() {
    volume=$1
    fixture_parent=$2
    repetitions=$3
    mode=$4
    "$BENCH_BINARY" "$volume" "$fixture_parent" "$repetitions" "$SMALL_FILE_COUNT" "$LARGE_FILE_MIB" "$mode"
}

[ -f "$SCRIPT_DIR/sweep-delete-benchmark.swift" ] || fail 'missing same-directory sweep-delete-benchmark.swift'
LIVE_SOURCE="$SCRIPT_DIR/sweep-delete-benchmark-live.swift"
LIVE_TOOL=${SWEEP_BENCH_LIVE_TOOL:-}
ACTIONS_SOURCE=${SWEEP_BENCH_ACTIONS_SOURCE:-}
if [ "$COMPILE_ONLY" -eq 1 ]; then
    [ -z "$LIVE_TOOL" ] || fail 'compile-only cannot use SWEEP_BENCH_LIVE_TOOL'
    [ ! -L "$COMPILE_DIR" ] || fail "refusing symlinked compile output directory: $COMPILE_DIR"
    mkdir -p "$COMPILE_DIR" || fail "cannot create compile output directory: $COMPILE_DIR"
    COMPILE_DIR=$(CDPATH='' cd -- "$COMPILE_DIR" && pwd -P) || fail 'cannot resolve compile output directory'
    BENCH_BINARY="$COMPILE_DIR/sweep-delete"
    LIVE_OUTPUT="$COMPILE_DIR/sweep-delete-live"
else
    BENCH_BINARY="$WORK/sweep-delete-benchmark"
    LIVE_OUTPUT="$WORK/sweep-delete-benchmark-live"
    if [ -n "${SWEEP_BENCH_BINARY:-}" ]; then
        case "$SWEEP_BENCH_BINARY" in /*) ;; *) fail 'SWEEP_BENCH_BINARY must be an absolute executable path' ;; esac
        [ -x "$SWEEP_BENCH_BINARY" ] || fail "SWEEP_BENCH_BINARY is not executable: $SWEEP_BENCH_BINARY"
        BENCH_BINARY="$SWEEP_BENCH_BINARY"
        [ -n "$LIVE_TOOL" ] || fail 'SWEEP_BENCH_BINARY requires a prebuilt SWEEP_BENCH_LIVE_TOOL'
    fi
fi
print_environment
if [ "$COMPILE_ONLY" -eq 1 ] || [ -z "${SWEEP_BENCH_BINARY:-}" ]; then
    xcrun swiftc -O -package-name Halcyon "$SCRIPT_DIR/sweep-delete-benchmark.swift" -o "$BENCH_BINARY" >&2
fi

if [ -n "$LIVE_TOOL" ] && [ -n "$ACTIONS_SOURCE" ]; then
    fail 'set either SWEEP_BENCH_LIVE_TOOL or SWEEP_BENCH_ACTIONS_SOURCE, not both'
fi
if [ -n "$LIVE_TOOL" ]; then
    case "$LIVE_TOOL" in /*) ;; *) fail 'SWEEP_BENCH_LIVE_TOOL must be an absolute executable path' ;; esac
    [ -x "$LIVE_TOOL" ] || fail "SWEEP_BENCH_LIVE_TOOL is not executable: $LIVE_TOOL"
    export SWEEP_BENCH_LIVE_TOOL="$LIVE_TOOL"
elif [ -f "$LIVE_SOURCE" ]; then
    if [ -n "$ACTIONS_SOURCE" ]; then
        case "$ACTIONS_SOURCE" in /*) ;; *) fail 'SWEEP_BENCH_ACTIONS_SOURCE must be an absolute path' ;; esac
        [ -f "$ACTIONS_SOURCE" ] || fail "SWEEP_BENCH_ACTIONS_SOURCE does not exist: $ACTIONS_SOURCE"
    fi
    PLATFORM_SWIFT_DIR="$ROOT/Sources/HalcyonPlatform/Sweep"
    [ -d "$PLATFORM_SWIFT_DIR" ] || fail "missing production Sweep sources: $PLATFORM_SWIFT_DIR"
    set --
    for source in "$PLATFORM_SWIFT_DIR"/*.swift; do
        [ -f "$source" ] || continue
        if [ -n "$ACTIONS_SOURCE" ] && [ "$(basename -- "$source")" = SweepFileActions.swift ]; then
            continue
        fi
        set -- "$@" "$source"
    done
    if [ -n "$ACTIONS_SOURCE" ]; then
        set -- "$@" "$ACTIONS_SOURCE"
    else
        set -- -DSWEEP_BENCH_PHASES "$@"
    fi
    xcrun --sdk macosx swiftc -O -whole-module-optimization -swift-version 6 -parse-as-library \
        -package-name Halcyon "$LIVE_SOURCE" "$@" -o "$LIVE_OUTPUT" >&2
    SWEEP_BENCH_LIVE_TOOL="$LIVE_OUTPUT"
    export SWEEP_BENCH_LIVE_TOOL
elif [ -n "$ACTIONS_SOURCE" ]; then
    fail 'SWEEP_BENCH_ACTIONS_SOURCE requires same-directory sweep-delete-benchmark-live.swift'
fi
if [ "$COMPILE_ONLY" -eq 1 ]; then
    [ -x "$BENCH_BINARY" ] || fail "compiled benchmark binary is missing: $BENCH_BINARY"
    [ -x "$SWEEP_BENCH_LIVE_TOOL" ] || fail "compiled live helper is missing: $SWEEP_BENCH_LIVE_TOOL"
    printf 'compiled driver=%s live-helper=%s\n' "$BENCH_BINARY" "$SWEEP_BENCH_LIVE_TOOL" >&2
    exit 0
fi

printf 'volume,shape,method,trial,status,visible_ms,total_ms,detail\n'

if [ "$SELECTOR" = all ] || [ "$SELECTOR" = host-apfs ]; then
    HOST_FIXTURE_PARENT="$WORK/host-apfs/fixtures"
    mkdir -p "$HOST_FIXTURE_PARENT"
    host_fs=$(disk_field "$WORK" 'File System Personality') || fail 'diskutil info failed for private work root'
    [ "$host_fs" = APFS ] || fail "private .build volume is $host_fs, expected APFS for host fixture"
    verify_volume host-apfs "$WORK" "$HOST_FIXTURE_PARENT" APFS -
    run_benchmark host-apfs "$HOST_FIXTURE_PARENT" "$REPETITIONS" direct
fi

if [ "$SELECTOR" = all ] || [ "$SELECTOR" = exfat ] || [ "$SELECTOR" = exfat-big ]; then
    EXFAT_ATTEMPTED=1
    volume_label=exfat-image
    volume_name=SweepExFAT
    if [ -n "$EXFAT_CLUSTER_SECTORS" ]; then
        volume_label="exfat-cluster-${EXFAT_CLUSTER_SECTORS}-image"
        volume_name=SweepExFATCluster
    fi
    make_image "$EXFAT_IMAGE" ExFAT "$volume_name"
    attach_image "$EXFAT_IMAGE" "$EXFAT_MOUNT"
    mkdir -p "$EXFAT_MOUNT/fixtures"
    verify_volume "$volume_label" "$EXFAT_MOUNT" "$EXFAT_MOUNT/fixtures" ExFAT "$EXFAT_MOUNT"
    run_benchmark "$volume_label" "$EXFAT_MOUNT/fixtures" "$REPETITIONS" all
fi

if [ "$SELECTOR" = all ] || [ "$SELECTOR" = apfs ] || [ "$SELECTOR" = apfs-trash ]; then
    APFS_ATTEMPTED=1
    make_image "$APFS_IMAGE" APFS SweepAPFS
    attach_image "$APFS_IMAGE" "$APFS_MOUNT"
    mkdir -p "$APFS_MOUNT/fixtures"
    verify_volume apfs-image "$APFS_MOUNT" "$APFS_MOUNT/fixtures" APFS "$APFS_MOUNT"
    if [ "$SELECTOR" = apfs ]; then
        run_benchmark apfs-image "$APFS_MOUNT/fixtures" "$REPETITIONS" apfs
    else
        run_benchmark apfs-trash-image "$APFS_MOUNT/fixtures" "$REPETITIONS" trash
    fi
fi

if [ "$SELECTOR" = all ] || [ "$SELECTOR" = fat32 ]; then
    FAT32_ATTEMPTED=1
    make_image "$FAT32_IMAGE" "MS-DOS FAT32" SweepFAT32
    attach_image "$FAT32_IMAGE" "$FAT32_MOUNT"
    mkdir -p "$FAT32_MOUNT/fixtures"
    verify_volume fat32-image "$FAT32_MOUNT" "$FAT32_MOUNT/fixtures" "MS-DOS FAT32" "$FAT32_MOUNT"
    run_benchmark fat32-image "$FAT32_MOUNT/fixtures" "$REPETITIONS" fat32
fi
