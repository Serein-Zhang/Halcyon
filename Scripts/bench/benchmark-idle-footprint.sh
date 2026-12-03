#!/bin/sh
# Build and compare isolated native Halcyon windows; never invoke the installed app.
set -eu

scripts=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
fail() { printf 'benchmark-idle-footprint: %s\n' "$*" >&2; exit 1; }
usage() { fail 'usage: benchmark-idle-footprint.sh build SOURCE OUTPUT | compare BEFORE AFTER OUTPUT [SECONDS [PAIRS]]'; }

build() {
    source=$(CDPATH= cd -- "$1" && pwd)
    mkdir "$2" || fail 'build output must be a new directory'
    output=$(CDPATH= cd -- "$2" && pwd)
    cp -R "$source/Sources" "$output/Sources"
    cp "$source/Package.swift" "$source/Package.resolved" "$output/"
    # SwiftPM requires the test-target paths, but this fixture does not build tests.
    cp -R "$source/Tests" "$output/Tests"
    (
        cd "$output"
        /usr/bin/patch -s --posix -f -p0 -F 0 < "$scripts/idle-footprint-isolation.patch"
        cp "$scripts/idle-footprint-entry.swift" Sources/HalcyonApp/App/HalcyonEntry.swift
    )
    nice -n 10 swift build --package-path "$output" -c release -j 4 \
        --disable-automatic-resolution --product Halcyon
    bin=$(nice -n 10 swift build --package-path "$output" -c release -j 4 --show-bin-path)
    contents="$output/IdleFootprint.app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
    cp "$bin/Halcyon" "$contents/MacOS/Halcyon"
    ditto "$bin/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
    if [ -d "$source/Resources/App/Localization" ]; then
        ditto "$source/Resources/App/Localization" "$contents/Resources"
    fi
    # A minimal, separate bundle: no helper, entitlements, update feed, intents metadata or app group.
    cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.serein.halcyon.idle-footprint</string>
<key>CFBundleName</key><string>Halcyon Measurement</string>
<key>CFBundleExecutable</key><string>Halcyon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
    codesign --force --sign - "$contents/MacOS/Halcyon"
    codesign --force --sign - "$output/IdleFootprint.app"
}

measure() {
    version=$1 executable=$2 mode=$3 history=$4 round=$5
    run="$output/$round-$mode-$history-$version"
    mkdir -p "$run/home/Library/Preferences" "$run/home/fixture"
    data="$run/home/fixture"
    CFFIXED_USER_HOME="$run/home" HALCYON_IDLE_FIXTURE_DATA="$data" \
        "$executable" "$mode" "$history" > "$run/app.log" 2>&1 &
    fixture_pid=$!
    attempts=0
    while [ ! -f "$data/ready" ]; do
        if ! kill -0 "$fixture_pid" 2>/dev/null || [ "$attempts" -ge 150 ]; then
            fail "$version/$mode/$history did not reach the requested state; see $run/app.log"
        fi
        attempts=$((attempts + 1))
        sleep .1
    done
    [ "$(cat "$data/ready")" = "$mode,$history" ] || fail 'unexpected fixture state'
    sleep 4
    "$output/measure-idle-process" "$fixture_pid" --duration-ms "$((seconds * 1000))" > "$run/metrics.csv"
    stop_fixture
    # File sizes are separate from the kernel's process-wide physical write counter.
    archive_files=0 archive_bytes=0
    if [ -d "$data/TelemetryArchive" ]; then
        counts=$(find "$data/TelemetryArchive" -type f -exec stat -f '%z' {} + | \
            awk '{n++; total+=$1} END {printf "%d %d", n, total}')
        archive_files=${counts% *}
        archive_bytes=${counts#* }
    fi
    actual=$(awk 'NR == 2 { print; seen=1 } END { if (!seen) exit 1 }' "$run/metrics.csv")
    if [ ! -s "$output/results.csv" ]; then
        columns=$(head -n 1 "$run/metrics.csv")
        printf 'pair,version,mode,history,%s,archive_files,archive_bytes\n' "$columns" > "$output/results.csv"
    fi
    printf '%s,%s,%s,%s,%s,%s,%s\n' "$round" "$version" "$mode" "$history" "$actual" \
        "$archive_files" "$archive_bytes" >> "$output/results.csv"
}

stop_fixture() {
    if [ -n "${fixture_pid:-}" ]; then
        kill "$fixture_pid" 2>/dev/null || :
        wait "$fixture_pid" 2>/dev/null || :
        fixture_pid=
    fi
}

compare() {
    before=$(CDPATH= cd -- "$1" && pwd)/Contents/MacOS/Halcyon
    after=$(CDPATH= cd -- "$2" && pwd)/Contents/MacOS/Halcyon
    for executable in "$before" "$after"; do
        plist="$(dirname "$(dirname "$executable")")/Info.plist"
        [ -x "$executable" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = 'com.serein.halcyon.idle-footprint' ] \
            || fail 'only the benchmark fixture may be run'
    done
    [ "$before" != "$after" ] || fail 'two independent builds are required'
    seconds=${4:-65} pairs=${5:-3}
    case $seconds in ''|*[!0-9]*) usage ;; esac
    case $pairs in ''|*[!0-9]*) usage ;; esac
    [ "$seconds" -gt 0 ] && [ "$seconds" -le 3600 ] && [ "$pairs" -gt 0 ] || usage
    mkdir "$3" || fail 'measurement output must be a new directory'
    output=$(CDPATH= cd -- "$3" && pwd)
    xcrun clang -std=c11 -O2 -Wall -Wextra -Werror \
        "$scripts/measure-idle-process.c" -o "$output/measure-idle-process"
    trap stop_fixture EXIT
    trap 'exit 1' HUP INT TERM
    round=1
    while [ "$round" -le "$pairs" ]; do
        if [ "$((round % 2))" -eq 1 ]; then scenarios='menu:off window:on menu:on window:off'
        else scenarios='window:off menu:on window:on menu:off'; fi
        for scenario in $scenarios; do
            mode=${scenario%:*} history=${scenario#*:}
            if [ "$((round % 2))" -eq 1 ]; then
                measure before "$before" "$mode" "$history" "$round"
                measure after "$after" "$mode" "$history" "$round"
            else
                measure after "$after" "$mode" "$history" "$round"
                measure before "$before" "$mode" "$history" "$round"
            fi
        done
        round=$((round + 1))
    done
    cat "$output/results.csv"
}

case ${1:-} in
    build) [ "$#" -eq 3 ] || usage; shift; build "$@" ;;
    compare) [ "$#" -ge 4 ] && [ "$#" -le 6 ] || usage; shift; compare "$@" ;;
    *) usage ;;
esac
