#!/bin/sh
set -eu
umask 077
export LC_ALL=C

fail() {
    printf 'sweep-unlink-parallel-probe: %s\n' "$1" >&2
    exit 1
}

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
SOURCE="$SCRIPT_DIR/sweep-unlink-parallel-probe.c"
PROBE="$SCRIPT_DIR/sweep-unlink-parallel-probe"
[ -f "$SOURCE" ] || fail "missing C source: $SOURCE"

if [ "$#" -gt 1 ]; then
    fail 'usage: sweep-unlink-parallel-probe.sh [REPORT_PATH]'
fi
RESULT_PATH=${1:-"$SCRIPT_DIR/ParUnlinkProbe.md"}
case "$RESULT_PATH" in
    /tmp/halcyon-unlink-probe/*|/private/tmp/halcyon-unlink-probe/*)
        fail 'report must be outside the private measurement directory' ;;
esac
[ ! -e "$RESULT_PATH" ] && [ ! -L "$RESULT_PATH" ] || fail "refusing to overwrite report: $RESULT_PATH"
RESULT_DIR=$(dirname -- "$RESULT_PATH")
[ -d "$RESULT_DIR" ] || fail "report directory does not exist: $RESULT_DIR"
RESULT_TMP="$RESULT_PATH.tmp.$$"
[ ! -e "$RESULT_TMP" ] && [ ! -L "$RESULT_TMP" ] || fail "temporary report already exists: $RESULT_TMP"

[ "$(/usr/bin/uname -s)" = Darwin ] || fail 'this probe must run on macOS'

REQUESTED_WORK=/tmp/halcyon-unlink-probe
[ ! -e "$REQUESTED_WORK" ] && [ ! -L "$REQUESTED_WORK" ] || \
    fail "refusing to reuse existing path: $REQUESTED_WORK"
mkdir -m 700 "$REQUESTED_WORK"
WORK_CREATED=1
WORK=$(CDPATH='' cd -P -- "$REQUESTED_WORK" && pwd -P)
EXPECTED_WORK="$(CDPATH='' cd -P -- /tmp && pwd -P)/halcyon-unlink-probe"
[ "$WORK" = "$EXPECTED_WORK" ] || fail "unexpected private work path: $WORK"
WORK_ID=$(/usr/bin/stat -f '%d:%i' "$WORK")
KEEP_WORK=0
CURRENT_MOUNT=

mount_state() {
    mount_snapshot=$(/sbin/mount) || return 2
    printf '%s\n' "$mount_snapshot" | /usr/bin/awk -v target="$1" \
        '$2 == "on" && $3 == target { found = 1 } END { exit(found ? 0 : 1) }'
}

mount_exists_under_work() {
    mount_snapshot=$(/sbin/mount) || return 2
    printf '%s\n' "$mount_snapshot" | /usr/bin/awk -v prefix="$WORK/" \
        '$2 == "on" && index($3, prefix) == 1 { found = 1 } END { exit(found ? 0 : 1) }'
}

cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    if [ -n "$CURRENT_MOUNT" ]; then
        if mount_state "$CURRENT_MOUNT"; then mount_status=0; else mount_status=$?; fi
        if [ "$mount_status" -eq 0 ]; then
            if ! /usr/bin/hdiutil detach -quiet "$CURRENT_MOUNT"; then
                printf 'sweep-unlink-parallel-probe: cannot detach %s; preserving %s\n' \
                    "$CURRENT_MOUNT" "$WORK" >&2
                KEEP_WORK=1
                status=1
            else
                if mount_state "$CURRENT_MOUNT"; then mount_status=0; else mount_status=$?; fi
                if [ "$mount_status" -eq 0 ]; then
                    printf 'sweep-unlink-parallel-probe: mount remains active at %s; preserving %s\n' \
                        "$CURRENT_MOUNT" "$WORK" >&2
                    KEEP_WORK=1
                    status=1
                elif [ "$mount_status" -ne 1 ]; then
                    printf 'sweep-unlink-parallel-probe: cannot verify mount state; preserving %s\n' \
                        "$WORK" >&2
                    KEEP_WORK=1
                    status=1
                fi
            fi
        elif [ "$mount_status" -ne 1 ]; then
            printf 'sweep-unlink-parallel-probe: cannot verify mount state; preserving %s\n' \
                "$WORK" >&2
            KEEP_WORK=1
            status=1
        fi
    fi

    if [ "${WORK_CREATED:-0}" = 1 ] && [ "$KEEP_WORK" -eq 0 ]; then
        if mount_exists_under_work; then mount_status=0; else mount_status=$?; fi
        if [ "$mount_status" -eq 0 ] || [ "$mount_status" -gt 1 ]; then
            printf 'sweep-unlink-parallel-probe: a mount remains under %s; preserving it\n' \
                "$WORK" >&2
            KEEP_WORK=1
            status=1
        fi
    fi
    if [ "${WORK_CREATED:-0}" = 1 ] && [ "$KEEP_WORK" -eq 0 ]; then
        current_id=$(/usr/bin/stat -f '%d:%i' "$WORK" 2>/dev/null || true)
        if [ "$current_id" != "$WORK_ID" ]; then
            printf 'sweep-unlink-parallel-probe: private directory identity changed; preserving %s\n' \
                "$WORK" >&2
            status=1
        else
            /bin/rm -rf -- "$WORK" || status=1
        fi
    fi
    exit "$status"
}
trap cleanup 0
trap 'exit 130' HUP INT TERM

DATA_MOUNT=$(/bin/df -P "$WORK" | /usr/bin/awk 'NR == 2 { print $NF }')
[ -n "$DATA_MOUNT" ] || fail 'cannot determine the /tmp filesystem mount point'
VOLUME_INFO=$(/usr/sbin/diskutil info "$DATA_MOUNT") || fail 'cannot inspect the /tmp volume'
VOLUME_FS=$(printf '%s\n' "$VOLUME_INFO" | /usr/bin/awk -F: \
    '/File System Personality:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }')
VOLUME_LOCATION=$(printf '%s\n' "$VOLUME_INFO" | /usr/bin/awk -F: \
    '/Device Location:/ { gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit }')
[ "$VOLUME_FS" = APFS ] || fail "/tmp is not on APFS (found: ${VOLUME_FS:-unknown})"
[ "$VOLUME_LOCATION" = Internal ] || \
    fail "/tmp is not on an internal device (found: ${VOLUME_LOCATION:-unknown})"

/usr/bin/clang -std=c11 -O2 -Wall -Wextra -Werror -pthread "$SOURCE" -o "$PROBE"

SAMPLES="$WORK/samples.tsv"
: > "$SAMPLES"
START_UPTIME=$(/usr/bin/uptime | tr '\n' ' ')
HOST=$(/bin/hostname)
MACOS_VERSION=$(/usr/bin/sw_vers -productVersion)
MACOS_BUILD=$(/usr/bin/sw_vers -buildVersion)
MACHINE=$(/usr/sbin/sysctl -n hw.model)
ARCH=$(/usr/bin/uname -m)
printf 'host=%s macos=%s (%s) arch=%s model=%s\n' \
    "$HOST" "$MACOS_VERSION" "$MACOS_BUILD" "$ARCH" "$MACHINE"
printf 'startup_volume=%s fs=%s location=%s; uptime=%s\n' \
    "$DATA_MOUNT" "$VOLUME_FS" "$VOLUME_LOCATION" "$START_UPTIME"
printf 'fixture=200 directories x 100 files x 4096 bytes; repetitions=3; sync+2s before each timed sample\n'

run_case() {
    case_fs=$1
    case_method=$2
    case_mount=$3
    case_repetition=$4
    case_threads=$5
    case_root="$case_mount/fixture"
    case_time_file="$WORK/time-$case_fs-$case_method-$case_repetition.txt"

    [ ! -e "$case_root" ] && [ ! -L "$case_root" ] || \
        fail "fixture path unexpectedly exists: $case_root"
    "$PROBE" create "$case_root" 200 100 4096 >/dev/null
    /bin/sync
    /bin/sleep 2
    case_uptime=$(/usr/bin/uptime | tr '\n' ' ')

    if [ "$case_method" = 'rm -rf' ]; then
        /usr/bin/time -p /bin/rm -rf -- "$case_root" 2>"$case_time_file"
        case_ms=$(/usr/bin/awk '$1 == "real" { printf "%.3f", $2 * 1000; found = 1; exit }
                                END { if (!found) exit 1 }' "$case_time_file")
    else
        case_output=$("$PROBE" delete "$case_root" "$case_threads")
        case_ms=$(printf '%s\n' "$case_output" | /usr/bin/awk '{
            for (field = 1; field <= NF; ++field) {
                if ($field ~ /^elapsed_ms=/) {
                    sub(/^elapsed_ms=/, "", $field)
                    print $field
                    exit
                }
            }
        }')
        [ -n "$case_ms" ] || fail "probe did not report elapsed time: $case_output"
    fi
    [ ! -e "$case_root" ] && [ ! -L "$case_root" ] || \
        fail "measurement left its fixture behind: $case_root"
    printf '%s\t%s\t%s\t%s\t%s\n' \
        "$case_fs" "$case_method" "$case_repetition" "$case_ms" "$case_uptime" >> "$SAMPLES"
    printf 'sample fs=%s method=%s repetition=%s elapsed_ms=%s uptime=%s\n' \
        "$case_fs" "$case_method" "$case_repetition" "$case_ms" "$case_uptime"
}

run_group() {
    group_fs=$1
    group_mount=$2
    for group_repetition in 1 2 3; do
        for group_threads in 1 2 4 8; do
            run_case "$group_fs" "T=$group_threads" "$group_mount" \
                "$group_repetition" "$group_threads"
        done
        run_case "$group_fs" 'rm -rf' "$group_mount" "$group_repetition" '-'
    done
}

assert_mounted_filesystem() {
    expected=$1
    mount_path=$2
    mount_snapshot=$(/sbin/mount) || fail 'cannot inspect mounted filesystems'
    mount_line=$(printf '%s\n' "$mount_snapshot" | /usr/bin/awk -v target="$mount_path" \
        '$2 == "on" && $3 == target { print; exit }')
    [ -n "$mount_line" ] || fail "image is not mounted at the private point: $mount_path"
    case "$expected:$mount_line" in
        apfs:*'(apfs,'*|exfat:*'(exfat,'*) ;;
        *) fail "unexpected filesystem at $mount_path: $mount_line" ;;
    esac
}

run_image_filesystem() {
    image_label=$1
    filesystem=$2
    image_slug=$3
    expected_fs=$4
    image_path="$WORK/$image_slug.sparseimage"
    mount_path="$WORK/mount-$image_slug"
    volume_name="HP${expected_fs}"

    mkdir -m 700 "$mount_path"
    /usr/bin/hdiutil create -quiet -type SPARSE -size 2g -fs "$filesystem" \
        -volname "$volume_name" "$image_path"
    CURRENT_MOUNT=$mount_path
    /usr/bin/hdiutil attach -quiet -nobrowse -noautoopen \
        -mountpoint "$mount_path" "$image_path"
    assert_mounted_filesystem "$expected_fs" "$mount_path"
    printf 'filesystem_start label=%s image=%s mount=%s\n' \
        "$image_label" "$image_path" "$mount_path"
    run_group "$image_label" "$mount_path"

    /usr/bin/hdiutil detach -quiet "$mount_path"
    if mount_state "$mount_path"; then mount_status=0; else mount_status=$?; fi
    [ "$mount_status" -eq 1 ] || fail "cannot verify image eject at $mount_path"
    CURRENT_MOUNT=
    rmdir "$mount_path"
    /bin/rm -f -- "$image_path"
    printf 'filesystem_done label=%s image_ejected=yes image_removed=yes\n' "$image_label"
}

median_ms() {
    /usr/bin/awk -F '\t' -v fs="$1" -v method="$2" '
        $1 == fs && $2 == method { count++; values[count] = $4 + 0 }
        END {
            if (count != 3) {
                printf "expected 3 samples for %s/%s, got %d\n", fs, method, count > "/dev/stderr"
                exit 2
            }
            for (left = 1; left <= count; ++left) {
                for (right = left + 1; right <= count; ++right) {
                    if (values[right] < values[left]) {
                        temporary = values[left]
                        values[left] = values[right]
                        values[right] = temporary
                    }
                }
            }
            printf "%.3f", values[2]
        }
    ' "$SAMPLES"
}

pretty_filesystem() {
    case "$1" in
        apfs-image) printf 'APFS sparse image' ;;
        exfat-default) printf 'ExFAT 默认簇 sparse image' ;;
        apfs-internal) printf 'APFS 内置盘 /tmp' ;;
        *) printf '%s' "$1" ;;
    esac
}

run_image_filesystem apfs-image APFS apfs-image apfs
run_image_filesystem exfat-default ExFAT exfat-default exfat

INTERNAL_ROOT="$WORK/internal-apfs"
mkdir -m 700 "$INTERNAL_ROOT"
printf 'filesystem_start label=apfs-internal path=%s volume=%s\n' \
    "$INTERNAL_ROOT" "$DATA_MOUNT"
run_group apfs-internal "$INTERNAL_ROOT"

{
    printf '# 按子目录并行删除探针\n\n'
    printf '## 环境与口径\n\n'
    printf -- '- 运行主机：`%s`；macOS %s（%s），%s，机型 `%s`。\n' \
        "$HOST" "$MACOS_VERSION" "$MACOS_BUILD" "$ARCH" "$MACHINE"
    printf -- '- `/tmp` 对应卷：`%s`，文件系统 `%s`，设备位置 `%s`；内置 APFS 对照在 `%s`，非映像。\n' \
        "$DATA_MOUNT" "$VOLUME_FS" "$VOLUME_LOCATION" "$INTERNAL_ROOT"
    printf -- '- 夹具：每次独立生成 200 个子目录、每目录 100 个 4 KiB 实写文件；每组 3 次。\n'
    printf -- '- 每个样本前执行 `sync` 并等待 2 秒；紧接测量前记录 `uptime`。未主动清空文件系统缓存。\n'
    printf -- '- 并行探针包含子目录内 `readdir`、逐文件 `fstatat(AT_SYMLINK_NOFOLLOW)` + `unlinkat`、子目录和根目录删除，以及线程创建/汇合；根目录的子目录枚举在计时外。\n'
    printf -- '- `/bin/rm -rf` 作为对照，计时含进程启动/退出，不具有同等的逐项核验语义。\n'
    printf -- '- APFS 与 ExFAT 各使用一个私有 2 GiB sparse image；ExFAT 使用 `hdiutil` 默认簇大小。测试完均 eject 并删除。\n\n'
    printf '## 中位数\n\n'
    printf '| 文件系统 | 删除方式 | 中位数 (ms) | 相对 T=1 加速比 |\n'
    printf '|---|---:|---:|---:|\n'
    for report_fs in apfs-image exfat-default apfs-internal; do
        baseline=$(median_ms "$report_fs" 'T=1')
        for report_method in 'T=1' 'T=2' 'T=4' 'T=8' 'rm -rf'; do
            value=$(median_ms "$report_fs" "$report_method")
            ratio=$(awk -v base="$baseline" -v sample="$value" \
                'BEGIN { if (sample == 0) exit 1; printf "%.2f", base / sample }')
            printf '| %s | `%s` | %s | %s× |\n' \
                "$(pretty_filesystem "$report_fs")" "$report_method" "$value" "$ratio"
        done
    done
    printf '\n## 建议\n\n'
    printf '以中位数相对 T=1 加速达到 1.10× 作为值得增加并行度的门槛；低于此值不建议为并行复杂度付出代价。\n\n'
    for report_fs in apfs-image exfat-default apfs-internal; do
        baseline=$(median_ms "$report_fs" 'T=1')
        best=$(awk -v one="$baseline" \
            -v two="$(median_ms "$report_fs" 'T=2')" \
            -v four="$(median_ms "$report_fs" 'T=4')" \
            -v eight="$(median_ms "$report_fs" 'T=8')" \
            'BEGIN { best_t = 1; best = one;
                    if (two < best) { best = two; best_t = 2 }
                    if (four < best) { best = four; best_t = 4 }
                    if (eight < best) { best = eight; best_t = 8 }
                    printf "%d %.3f %.2f", best_t, best, one / best }')
        best_threads=$(printf '%s\n' "$best" | awk '{print $1}')
        best_ms=$(printf '%s\n' "$best" | awk '{print $2}')
        best_ratio=$(printf '%s\n' "$best" | awk '{print $3}')
        if awk -v ratio="$best_ratio" 'BEGIN { exit !(ratio >= 1.10) }'; then
            printf -- '- %s：T=%s 最快（%s ms，较 T=1 为 %s×），达到门槛；值得采用该并行度。\n' \
                "$(pretty_filesystem "$report_fs")" "$best_threads" "$best_ms" "$best_ratio"
        else
            printf -- '- %s：最快为 T=%s（%s ms，较 T=1 为 %s×），未达到门槛；不值得并行。\n' \
                "$(pretty_filesystem "$report_fs")" "$best_threads" "$best_ms" "$best_ratio"
        fi
    done
    printf '\n## 单次记录与负载\n\n'
    printf '| 文件系统 | 方法 | 次数 | 耗时 (ms) | 测量前 uptime |\n'
    printf '|---|---:|---:|---:|---|
'
    while IFS="$(printf '\t')" read -r sample_fs sample_method sample_repetition sample_ms sample_uptime; do
        [ -n "$sample_fs" ] || continue
        printf '| %s | `%s` | %s | %s | %s |\n' \
            "$(pretty_filesystem "$sample_fs")" "$sample_method" \
            "$sample_repetition" "$sample_ms" "$sample_uptime"
    done < "$SAMPLES"
    printf '\n负载起点：`%s`。每一条 `uptime` 均对应其紧邻测量前的负载记录。\n' "$START_UPTIME"
} > "$RESULT_TMP"

mv "$RESULT_TMP" "$RESULT_PATH"
printf 'report=%s\n' "$RESULT_PATH"
