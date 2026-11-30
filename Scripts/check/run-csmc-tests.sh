#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-smc-tests.XXXXXX")
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

xcrun clang++ -std=c++14 -Wall -Wextra -Werror -fno-exceptions -fno-rtti \
    -I "$ROOT/Sources/CSMC/include" \
    "$ROOT/Sources/CSMC/SMCTelemetry.cpp" \
    "$ROOT/Tests/CSMCTelemetryTests/SMCTelemetryTests.cpp" \
    -o "$WORK/SMCTelemetryTests"
"$WORK/SMCTelemetryTests"
