#!/bin/sh
set -eu
export LC_ALL=C

fail() {
    printf 'sweep-startup-baseline: %s\n' "$1" >&2
    exit 1
}

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
BENCH="$SCRIPT_DIR/sweep-scan-benchmark.sh"
[ -x "$BENCH" ] || fail "missing benchmark driver: $BENCH"

REPEATS=${SWEEP_BENCH_REPEATS:-3}
case "$REPEATS" in
    ''|*[!0-9]*) fail 'SWEEP_BENCH_REPEATS must be an integer of at least 3' ;;
esac
[ "$REPEATS" -ge 3 ] || fail 'SWEEP_BENCH_REPEATS must be at least 3'
BUSY_MS=${SWEEP_BENCH_BUSY_MS:-4}
case "$BUSY_MS" in
    4|16|32) ;;
    *) fail 'SWEEP_BENCH_BUSY_MS must be 4, 16 or 32' ;;
esac
RUN_LABEL=${SWEEP_BENCH_LABEL:-baseline}
PROFILE_SUGGESTIONS=${SWEEP_BENCH_PROFILE_SUGGESTIONS:-0}
case "$PROFILE_SUGGESTIONS" in
    0|1) ;;
    *) fail 'SWEEP_BENCH_PROFILE_SUGGESTIONS must be 0 or 1' ;;
esac

ORIGINAL_TMPDIR=${TMPDIR:-/tmp}
BASE_TMPDIR=$(CDPATH='' cd -P -- "$ORIGINAL_TMPDIR" && pwd -P) || fail 'TMPDIR must exist'
RUN_ROOT=$(mktemp -d "${BASE_TMPDIR%/}/sweep-startup-base.XXXXXX") || fail 'cannot create a private result directory'
chmod 700 "$RUN_ROOT"

cleanup() {
    if [ "${OWN_WORKSPACE:-0}" = 1 ] && [ -n "${WORKSPACE:-}" ] && [ -d "$WORKSPACE" ]; then
        "$BENCH" cleanup "$WORKSPACE" >/dev/null 2>&1 || :
    fi
    case "${RUN_ROOT:-}" in
        "${BASE_TMPDIR%/}"/sweep-startup-base.*) [ ! -d "$RUN_ROOT" ] || rm -rf -- "$RUN_ROOT" ;;
        *) printf 'sweep-startup-baseline: refusing unexpected cleanup path\n' >&2 ;;
    esac
}
trap cleanup EXIT HUP INT TERM

# The scan driver verifies that each private workspace is on the internal startup Data volume.
TMPDIR=$BASE_TMPDIR
export TMPDIR
printf 'run_label=%s host=%s repeats=%s scope=--startup-group main_busy_ms=%s\n' "$RUN_LABEL" "$(hostname)" "$REPEATS" "$BUSY_MS"
printf 'environment macos=%s build=%s arch=%s model=%s memory_bytes=%s\n' \
    "$(/usr/bin/sw_vers -productVersion)" \
    "$(/usr/bin/sw_vers -buildVersion)" \
    "$(/usr/bin/uname -m)" \
    "$(/usr/sbin/sysctl -n hw.model)" \
    "$(/usr/sbin/sysctl -n hw.memsize)"
printf 'swift_version=%s\n' "$(/usr/bin/xcrun swift --version | /usr/bin/head -n 1)"
printf 'cold_definition=empty_private_index hot_definition=prior_process_index fs_caches=not_flushed\n'
printf 'load_start=%s\n' "$(/usr/sbin/sysctl -n vm.loadavg)"

run_timed() {
    label=$1
    mode=$2
    ui_data=$3
    profile=$4
    output="$RUN_ROOT/$label.out"
    time_output="$RUN_ROOT/$label.time"

    if [ "$ui_data" = 1 ]; then
        /usr/bin/time -l /usr/bin/env SWEEP_BENCH_UI_DATA=1 \
            "$BENCH" service "$WORKSPACE" --startup-group "$mode" "$BUSY_MS" >"$output" 2>"$time_output" &
    else
        /usr/bin/time -l "$BENCH" service "$WORKSPACE" --startup-group "$mode" "$BUSY_MS" \
            >"$output" 2>"$time_output" &
    fi
    driver_pid=$!

    if [ "$profile" = 1 ]; then
        attempts=0
        while [ "$attempts" -lt 40 ] && kill -0 "$driver_pid" 2>/dev/null; do
            profile_pid=$(/usr/bin/pgrep -f "$WORKSPACE/sweep-service-benchmark service" | /usr/bin/head -n 1 || true)
            if [ -n "$profile_pid" ]; then
                if /usr/bin/sample "$profile_pid" 8 1 -file "$RUN_ROOT/profile.txt" >/dev/null 2>&1; then
                    printf 'profile_status=captured pid=%s\n' "$profile_pid"
                else
                    printf 'profile_status=failed pid=%s\n' "$profile_pid"
                fi
                break
            fi
            attempts=$((attempts + 1))
            /bin/sleep 0.25
        done
        if [ "$attempts" -ge 40 ]; then printf 'profile_status=process_not_found\n'; fi
    elif [ "$profile" = 2 ]; then
        attempts=0
        while [ "$attempts" -lt 3000 ] && kill -0 "$driver_pid" 2>/dev/null; do
            if /usr/bin/grep -Fq 'ui_smart_clean_suggestion_begin' "$output"; then
                profile_pid=$(/usr/bin/pgrep -f "$WORKSPACE/sweep-service-benchmark service" | /usr/bin/head -n 1 || true)
                if [ -n "$profile_pid" ]; then
                    if /usr/bin/sample "$profile_pid" 1 1 -file "$RUN_ROOT/suggestion-profile.txt" >/dev/null 2>&1; then
                        printf 'suggestion_profile_status=captured pid=%s\n' "$profile_pid"
                    else
                        printf 'suggestion_profile_status=failed pid=%s\n' "$profile_pid"
                    fi
                else
                    printf 'suggestion_profile_status=process_not_found\n'
                fi
                break
            fi
            attempts=$((attempts + 1))
            /bin/sleep 0.01
        done
        if [ "$attempts" -ge 3000 ]; then
            printf 'suggestion_profile_status=marker_not_found\n'
        fi
    fi

    if ! wait "$driver_pid"; then
        cat "$output" >&2 || :
        cat "$time_output" >&2 || :
        fail "benchmark run failed: $label"
    fi
    log_path=$(/usr/bin/sed -n 's/^log=//p' "$time_output" | /usr/bin/tail -n 1)
    case "$log_path" in
        "$WORKSPACE"/service.*) /bin/rm -f -- "$log_path" ;;
        *) fail "unexpected private service log: $log_path" ;;
    esac
}

OWN_WORKSPACE=0
if [ -n "${SWEEP_BENCH_WORKSPACE:-}" ]; then
    WORKSPACE=$SWEEP_BENCH_WORKSPACE
else
    OWN_WORKSPACE=1
    WORKSPACE=$("$BENCH" service-compile --startup-group)
fi
case "$WORKSPACE" in
    "$BASE_TMPDIR"/sweep-scan-bench.??????) ;;
    *) fail "unexpected benchmark workspace: $WORKSPACE" ;;
esac
OWNER_MARKER="$WORKSPACE/.sweep-scan-bench-owner"
[ ! -L "$OWNER_MARKER" ] && [ -f "$OWNER_MARKER" ] &&
    [ "$(cat -- "$OWNER_MARKER")" = "sweep-scan-benchmark-v1:$WORKSPACE." ] ||
    fail "invalid private workspace marker: $OWNER_MARKER"
INDEX_ROOT="$WORKSPACE/service-index---startup-group"
PROFILE_MODE=0
if [ "$PROFILE_SUGGESTIONS" = 1 ]; then PROFILE_MODE=2; fi
sample=1
while [ "$sample" -le "$REPEATS" ]; do
    run_timed "cold-$sample" cold 0 0
    run_timed "warm-$sample" warm 0 0
    [ -d "$INDEX_ROOT" ] || fail "missing private index directory: $INDEX_ROOT"
    /bin/rm -rf -- "$INDEX_ROOT"
    if [ "$sample" -eq "$REPEATS" ]; then
        run_timed ui plain 1 "$PROFILE_MODE"
    fi
    sample=$((sample + 1))
done
printf 'load_finish=%s\n' "$(/usr/sbin/sysctl -n vm.loadavg)"
if [ "$OWN_WORKSPACE" = 1 ]; then
    "$BENCH" cleanup "$WORKSPACE" >/dev/null
    OWN_WORKSPACE=0
fi

python3 - "$RUN_ROOT" "$REPEATS" "$RUN_LABEL" <<'PY'
from pathlib import Path
import re
import statistics
import sys

import os
root = Path(sys.argv[1])
repeats = int(sys.argv[2])
run_label = sys.argv[3]

def fields(line):
    return dict(re.findall(r"([A-Za-z_]+)=([^\s]+)", line))

def read_sample(kind, index):
    label = f"{kind}-{index}"
    output = (root / f"{label}.out").read_text(errors="replace")
    timing = (root / f"{label}.time").read_text(errors="replace")
    total = next((line for line in output.splitlines() if line.startswith("service_total ")), "")
    values = fields(total)
    rss_match = re.search(r"^\s*(\d+)\s+maximum resident set size", timing, re.MULTILINE)
    if not values or not rss_match:
        raise SystemExit(f"missing scan totals or /usr/bin/time -l RSS in {label}")
    return {
        "total_ms": float(values["total_ms"]),
        "items": int(values["items"]),
        "rss_bytes": int(rss_match.group(1)),
        "skipped_mounts": int(values.get("skipped_mounts", "-1")),
        "complete": values.get("complete", "unknown"),
        "output": output,
    }

for kind in ("cold", "warm"):
    samples = [read_sample(kind, index) for index in range(1, repeats + 1)]
    total_median = statistics.median(value["total_ms"] for value in samples)
    rss_median = statistics.median(value["rss_bytes"] for value in samples)
    entries = ",".join(str(value["items"]) for value in samples)
    skipped = ",".join(str(value["skipped_mounts"]) for value in samples)
    complete = ",".join(str(value["complete"]) for value in samples)
    times = ",".join(f"{value['total_ms']:.3f}" for value in samples)
    rss = ",".join(str(value["rss_bytes"]) for value in samples)
    print(f"scan run_label={run_label} mode={kind} runs={repeats} median_scan_ms={total_median:.3f} "
          f"median_maxrss_bytes={rss_median:.0f} entries_each={entries} skipped_mounts_each={skipped} "
          f"complete_each={complete} scan_ms_each={times} maxrss_bytes_each={rss}")
    for index, sample in enumerate(samples, 1):
        for line in sample["output"].splitlines():
            if line.startswith("service_finished "):
                values = fields(line)
                component = values.get("component", "unknown")
                print(f"component mode={kind} sample={index} name={component} "
                      f"scan_ms={values.get('end_to_end_ms', 'unknown')} entries={values.get('items', 'unknown')}")

ui_output = (root / "ui.out").read_text(errors="replace")
ui_time = (root / "ui.time").read_text(errors="replace")
ui_total = next((line for line in ui_output.splitlines() if line.startswith("service_total ")), "")
ui_values = fields(ui_total)
print(f"ui_scan_status run_label={run_label} complete={ui_values.get('complete', 'unknown')} "
      f"skipped_mounts={ui_values.get('skipped_mounts', 'unknown')} "
      f"permission_denied={ui_values.get('permission_denied', 'unknown')} "
      f"other_unreadable={ui_values.get('other_unreadable', 'unknown')}")
ui_rss = re.search(r"^\s*(\d+)\s+maximum resident set size", ui_time, re.MULTILINE)
print(f"ui_full_scan_maxrss_bytes={ui_rss.group(1) if ui_rss else 'unavailable'} "
      "note=includes_data_layer_workloads_not_used_for_scan_memory_median")
for line in ui_output.splitlines():
    if line.startswith("ui_"):
        print(line)

profile = root / "profile.txt"
if profile.exists():
    lines = profile.read_text(errors="replace").splitlines()
    start = next((index for index, line in enumerate(lines) if "Call graph:" in line), None)
    print("profile_excerpt_begin")
    excerpt = lines[start:start + 55] if start is not None else lines[:55]
    for line in excerpt:
        print("profile " + line)
    print("profile_excerpt_end")
else:
    print("profile_status=unavailable")
suggestion_profile = root / "suggestion-profile.txt"
if suggestion_profile.exists():
    lines = suggestion_profile.read_text(errors="replace").splitlines()
    start = next((index for index, line in enumerate(lines) if "Call graph:" in line), None)
    print("suggestion_profile_excerpt_begin")
    excerpt = lines[start:start + 55] if start is not None else lines[:55]
    for line in excerpt:
        print("suggestion_profile " + line)
    print("suggestion_profile_excerpt_end")
elif os.environ.get("SWEEP_BENCH_PROFILE_SUGGESTIONS") == "1":
    print("suggestion_profile_status=unavailable")
PY
