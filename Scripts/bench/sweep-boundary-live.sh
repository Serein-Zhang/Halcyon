#!/bin/sh
set -eu

fail() {
    printf 'sweep-boundary-live: %s\n' "$1" >&2
    exit 1
}
MODE=run
CLEANUP_BUILD_PATH=
case "$#" in
    0) ;;
    1)
        [ "$1" = "--build-only" ] || fail 'usage: sweep-boundary-live [--build-only | --cleanup-build WORKSPACE]'
        MODE=build-only ;;
    2)
        [ "$1" = "--cleanup-build" ] || fail 'usage: sweep-boundary-live [--build-only | --cleanup-build WORKSPACE]'
        MODE=cleanup-build
        CLEANUP_BUILD_PATH=$2 ;;
    *) fail 'usage: sweep-boundary-live [--build-only | --cleanup-build WORKSPACE]' ;;
esac

SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" && pwd -P)
PROJECT_ROOT=$(CDPATH='' cd -P -- "$SCRIPT_DIR/../.." && pwd -P)
SOURCE_ROOT=$PROJECT_ROOT
BUILD_ROOT=$PROJECT_ROOT/.build
FIXTURE_ROOT=$HOME/halcyon-sweep-BoundaryLive
REPORT=${HALCYON_BOUNDARY_REPORT:-$PROJECT_ROOT/.omp/artifacts/SweepPolish/BoundaryLive.md}

[ -f "$SOURCE_ROOT/Package.swift" ] && [ -d "$SOURCE_ROOT/Sources/HalcyonPlatform/Sweep" ] && \
    [ -d "$SOURCE_ROOT/Sources/HalcyonCore/Sweep" ] || fail "invalid Halcyon source root: $SOURCE_ROOT"
[ ! -L "$BUILD_ROOT" ] || fail "refusing symlinked build root: $BUILD_ROOT"
mkdir -p "$BUILD_ROOT"
BUILD_ROOT=$(CDPATH='' cd -P -- "$BUILD_ROOT" && pwd -P)
[ "$BUILD_ROOT" = "$PROJECT_ROOT/.build" ] || fail 'build root resolves outside the worktree'
if [ "$MODE" = "cleanup-build" ]; then
    case "$CLEANUP_BUILD_PATH" in
        "$BUILD_ROOT"/sweep-boundary-live.*) ;;
        *) fail "refusing build workspace outside .build: $CLEANUP_BUILD_PATH" ;;
    esac
    [ ! -L "$CLEANUP_BUILD_PATH" ] && [ -d "$CLEANUP_BUILD_PATH" ] || fail 'refusing missing or symlinked build workspace'
    WORK=$(CDPATH='' cd -P -- "$CLEANUP_BUILD_PATH" && pwd -P) || fail 'cannot resolve build workspace'
    [ "$WORK" = "$CLEANUP_BUILD_PATH" ] || fail 'build workspace path is not canonical'
    [ "$(stat -f '%u' "$WORK")" = "$(id -u)" ] || fail 'build workspace is not owned by the current user'
    BUILD_OWNER_MARKER="$WORK/.boundary-live-build-owner"
    [ -f "$BUILD_OWNER_MARKER" ] && [ ! -L "$BUILD_OWNER_MARKER" ] || fail 'build workspace owner marker is missing'
    expected_marker=$(printf 'sweep-boundary-live-build-v1\n%s/sweep-boundary-live' "$WORK")
    actual_marker=$(cat "$BUILD_OWNER_MARKER")
    [ "$actual_marker" = "$expected_marker" ] || fail 'build workspace owner marker does not match'
    rm -rf "$WORK"
    printf 'build_workspace_removed=%s\n' "$WORK"
    exit 0
fi

case "$REPORT" in
    /*) ;;
    *) fail '--report path must be absolute (set HALCYON_BOUNDARY_REPORT)' ;;
esac
case "$REPORT" in
    "$FIXTURE_ROOT"/*|"$BUILD_ROOT"/*) fail 'report path must not be inside the fixture or build workspace' ;;
esac
[ ! -L "$REPORT" ] || fail "refusing symlinked report path: $REPORT"
mkdir -p "$(dirname -- "$REPORT")"

WORK=
BINARY=
RUNNER_PID=
REPORT_TMP=
PREFIX=
FIXTURE_CREATED=0
RUNNER_STARTED=0
KEEP_BUILD=0

cleanup() {
    status=$?
    trap - 0 HUP INT TERM
    cleanup_ok=1
    if [ -n "$RUNNER_PID" ]; then
        kill "$RUNNER_PID" 2>/dev/null || :
        wait "$RUNNER_PID" 2>/dev/null || :
    fi
    if [ "$RUNNER_STARTED" -eq 1 ] && [ -d "$FIXTURE_ROOT" ] && [ -n "$BINARY" ] && [ -x "$BINARY" ]; then
    if [ "${HALCYON_BOUNDARY_GUI_UID:-0}" -gt 0 ] && [ "$HALCYON_BOUNDARY_GUI_UID" -ne "$(id -u)" ]; then
            if ! /bin/launchctl asuser "$HALCYON_BOUNDARY_GUI_UID" "$BINARY" --cleanup-only "$FIXTURE_ROOT" "$PREFIX" >/dev/null 2>&1; then
                printf 'sweep-boundary-live: cleanup-only failed; preserving fixture and build workspace: %s\n' "$FIXTURE_ROOT" >&2
                cleanup_ok=0
            fi
        elif ! "$BINARY" --cleanup-only "$FIXTURE_ROOT" "$PREFIX" >/dev/null 2>&1; then
            printf 'sweep-boundary-live: cleanup-only failed; preserving fixture and build workspace: %s\n' "$FIXTURE_ROOT" >&2
            cleanup_ok=0
        fi
    fi
    if [ "$FIXTURE_CREATED" -eq 1 ] && [ "$cleanup_ok" -eq 1 ] && [ -d "$FIXTURE_ROOT" ] && [ ! -L "$FIXTURE_ROOT" ]; then
        if [ -n "$PREFIX" ] && [ -f "$FIXTURE_ROOT/.boundary-live-owner" ]; then
            expected_marker=$(printf 'sweep-boundary-live-v1\n%s' "$PREFIX")
            actual_marker=$(cat "$FIXTURE_ROOT/.boundary-live-owner")
            [ "$actual_marker" = "$expected_marker" ] || cleanup_ok=0
        elif [ "$RUNNER_STARTED" -eq 1 ]; then
            cleanup_ok=0
        fi
        if [ "$cleanup_ok" -eq 1 ] && [ "$(stat -f '%u' "$FIXTURE_ROOT")" = "$(id -u)" ]; then
            rm -rf "$FIXTURE_ROOT"
        else
            printf 'sweep-boundary-live: fixture ownership could not be verified; preserving %s\n' "$FIXTURE_ROOT" >&2
            cleanup_ok=0
        fi
    fi
    if [ -n "$REPORT_TMP" ] && [ -e "$REPORT_TMP" ] && [ ! -L "$REPORT_TMP" ]; then rm -f "$REPORT_TMP"; fi
    if [ "$cleanup_ok" -eq 1 ] && [ "$KEEP_BUILD" -eq 0 ] && [ -n "$WORK" ]; then
        case "$WORK" in
            "$BUILD_ROOT"/sweep-boundary-live.*)
                BUILD_OWNER_MARKER="$WORK/.boundary-live-build-owner"
                expected_marker=$(printf 'sweep-boundary-live-build-v1\n%s/sweep-boundary-live' "$WORK")
                if [ ! -L "$WORK" ] && [ -f "$BUILD_OWNER_MARKER" ] && [ ! -L "$BUILD_OWNER_MARKER" ] &&
                   [ "$(cat "$BUILD_OWNER_MARKER")" = "$expected_marker" ]; then
                    rm -rf "$WORK"
                else
                    printf 'sweep-boundary-live: build workspace ownership could not be verified; preserving %s\n' "$WORK" >&2
                    cleanup_ok=0
                fi ;;
            *)
                printf 'sweep-boundary-live: refusing to remove unexpected workspace: %s\n' "$WORK" >&2
                cleanup_ok=0 ;;
        esac
    fi
    if [ "$cleanup_ok" -eq 0 ] && [ "$status" -eq 0 ]; then
        status=1
    fi
    exit "$status"
}

trap cleanup 0
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if [ "$MODE" = "run" ]; then
    [ ! -e "$FIXTURE_ROOT" ] && [ ! -L "$FIXTURE_ROOT" ] || \
        fail "fixture already exists; preserving it: $FIXTURE_ROOT"
    mkdir -m 700 "$FIXTURE_ROOT"
    FIXTURE_CREATED=1
    [ "$(stat -f '%u' "$FIXTURE_ROOT")" = "$(id -u)" ] || fail 'fixture is not owned by the current user'
    chmod 700 "$FIXTURE_ROOT"
    [ "$(stat -f '%Lp' "$FIXTURE_ROOT")" = 700 ] || fail 'fixture permissions are not 0700'
    PREFIX="hlcn-bl-$(uuidgen | tr -d '-' | tr '[:upper:]' '[:lower:]')-"
    printf 'sweep-boundary-live-v1\n%s\n' "$PREFIX" > "$FIXTURE_ROOT/.boundary-live-owner"
    chmod 600 "$FIXTURE_ROOT/.boundary-live-owner"
fi

WORK=$(mktemp -d "$BUILD_ROOT/sweep-boundary-live.XXXXXX") || fail 'cannot create private build root'
WORK=$(CDPATH='' cd -P -- "$WORK" && pwd -P) || fail 'cannot resolve private build root'
case "$WORK" in "$BUILD_ROOT"/sweep-boundary-live.*) ;; *) fail "private workspace escapes .build: $WORK" ;; esac
[ "$(stat -f '%u' "$WORK")" = "$(id -u)" ] || fail 'private workspace is not owned by the current user'
chmod 700 "$WORK"
[ "$(stat -f '%Lp' "$WORK")" = 700 ] || fail 'private workspace permissions are not 0700'
BUILD_OWNER_MARKER="$WORK/.boundary-live-build-owner"
printf 'sweep-boundary-live-build-v1\n%s/sweep-boundary-live' "$WORK" > "$BUILD_OWNER_MARKER"
chmod 600 "$BUILD_OWNER_MARKER"

PLATFORM_SWEEP="$WORK/platform-sweep"
MODULE_CACHE="$WORK/module-cache"
mkdir -m 700 "$PLATFORM_SWEEP" "$MODULE_CACHE"
for source in "$SOURCE_ROOT"/Sources/HalcyonPlatform/Sweep/*.swift; do
    cp "$source" "$PLATFORM_SWEEP/"
done

cat > "$WORK/SweepBoundaryLiveHooks.swift" <<'SWIFT'
import Foundation
import HalcyonPlatform
import os

package struct SweepBoundaryActionCounts: Sendable {
    package let trash: Int
    package let prepareDirect: Int
    package let direct: Int
    package let undo: Int
    package let outsideFixture: Int
}

package final class SweepBoundaryLiveProbe: @unchecked Sendable {
    fileprivate struct State {
        var allowedRoots: Set<String>
        var trash = 0
        var prepareDirect = 0
        var direct = 0
        var undo = 0
        var outsideFixture = 0
    }
    fileprivate enum Action: Sendable {
        case trash
        case prepareDirect
        case direct
        case undo
        case outsideFixture
    }

    private let state: OSAllocatedUnfairLock<State>

    package init(fixtureRoot: URL) {
        let path = fixtureRoot.resolvingSymlinksInPath().standardizedFileURL.path
        state = OSAllocatedUnfairLock(initialState: State(allowedRoots: [path]))
    }

    private func isAllowed(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return state.withLock { current in
            current.allowedRoots.contains { root in
                path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
            }
        }
    }

    package func snapshot() -> SweepBoundaryActionCounts {
        state.withLock { SweepBoundaryActionCounts(
            trash: $0.trash, prepareDirect: $0.prepareDirect, direct: $0.direct,
            undo: $0.undo, outsideFixture: $0.outsideFixture
        ) }
    }

    fileprivate func record(_ action: Action) {
        state.withLock { current in
            switch action {
            case .trash: current.trash += 1
            case .prepareDirect: current.prepareDirect += 1
            case .direct: current.direct += 1
            case .undo: current.undo += 1
            case .outsideFixture: current.outsideFixture += 1
            }
        }
    }

    fileprivate func permit(_ url: URL) throws {
        guard isAllowed(url) else {
            record(.outsideFixture)
            throw SweepFailure.protectedLocation
        }
    }
}

extension LiveSweepService {
    package static func boundaryLive(probe: SweepBoundaryLiveProbe) -> LiveSweepService {
        let actions = SweepActionOperations(
            trash: { candidate, checkCancellation in
                probe.record(.trash)
                try probe.permit(candidate.url)
                let platform = await SweepFileActions.live()
                return try platform.trash(candidate, checkCancellation: checkCancellation)
            },
            prepareDirectDeletion: { candidates, checkCancellation in
                probe.record(.prepareDirect)
                for candidate in candidates { try probe.permit(candidate.url) }
                let platform = await SweepFileActions.live()
                return try platform.prepareDirectDeletion(candidates, checkCancellation: checkCancellation)
            },
            deleteImmediately: { plan, checkCancellation, report in
                probe.record(.direct)
                let platform = await SweepFileActions.live()
                return try platform.deleteImmediately(plan, checkCancellation: checkCancellation, report: report)
            },
            undo: { record, checkCancellation in
                probe.record(.undo)
                try probe.permit(record.originalURL)
                let platform = await SweepFileActions.live()
                try platform.undo(record, checkCancellation: checkCancellation)
            }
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
extension SweepSelection {
    package static func boundaryForged(scanID: UUID, path: URL) -> SweepSelection {
        SweepSelection(scanID: scanID, paths: [path], usage: SweepUsage(allocated: 0, logical: 0))
    }
}

extension SweepConfirmation {
    package static func boundaryForged() -> SweepConfirmation {
        SweepConfirmation(id: UUID(), itemCount: 1, usage: SweepUsage(allocated: 0, logical: 0))
    }
}
SWIFT

xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
    -parse-as-library -module-cache-path "$MODULE_CACHE" \
    -module-name HalcyonPlatform -emit-module -emit-object \
    -emit-module-path "$WORK/HalcyonPlatform.swiftmodule" -o "$WORK/HalcyonPlatform.o" \
    "$PLATFORM_SWEEP"/*.swift \
    "$SOURCE_ROOT/Sources/HalcyonPlatform/DailyTools/DailyToolsSystemContracts.swift"

xcrun --no-cache swiftc -O -whole-module-optimization -swift-version 6 -package-name Halcyon \
    -parse-as-library -module-cache-path "$MODULE_CACHE" -I "$WORK" \
    -module-name HalcyonCore -emit-module -emit-object \
    -emit-module-path "$WORK/HalcyonCore.swiftmodule" -o "$WORK/HalcyonCore.o" \
    "$SOURCE_ROOT"/Sources/HalcyonCore/Sweep/*.swift \
    "$SOURCE_ROOT/Sources/HalcyonCore/App/ModuleServices.swift" \
    "$WORK/SweepBoundaryLiveHooks.swift"

BINARY="$WORK/sweep-boundary-live"
xcrun --no-cache swiftc -O -swift-version 6 -package-name Halcyon -parse-as-library \
    -module-cache-path "$MODULE_CACHE" -I "$WORK" \
    "$SCRIPT_DIR/sweep-boundary-live.swift" \
    "$WORK/HalcyonCore.o" "$WORK/HalcyonPlatform.o" -o "$BINARY"
if [ "$MODE" = "build-only" ]; then
    KEEP_BUILD=1
    printf 'runner_binary=%s\n' "$BINARY"
    exit 0
fi

RAW="$WORK/BoundaryLive.stdout.md"
PIPE="$WORK/runner.pipe"
mkfifo "$PIPE"
CONSOLE_UID=$(stat -f '%u' /dev/console 2>/dev/null || printf '0')
CONSOLE_USER=$(stat -f '%Su' /dev/console 2>/dev/null || printf 'unknown')
GUI_UID=$CONSOLE_UID
GUI_USER=$CONSOLE_USER
HALCYON_BOUNDARY_GUI_MODE=launchctl-asuser-console
if [ "$CONSOLE_UID" -eq 0 ]; then
    SEREIN_UID=$(id -u sereinzhang 2>/dev/null || printf '0')
    if [ "$SEREIN_UID" -gt 0 ]; then
        GUI_UID=$SEREIN_UID
        GUI_USER=sereinzhang
        HALCYON_BOUNDARY_GUI_MODE=launchctl-asuser-sereinzhang
    else
        GUI_UID=0
        HALCYON_BOUNDARY_GUI_MODE=ssh-session-no-console-user
    fi
fi
if [ "$GUI_UID" -eq "$(id -u)" ]; then
    HALCYON_BOUNDARY_GUI_MODE=ssh-direct-current-user
fi
HALCYON_BOUNDARY_GUI_UID=$GUI_UID
HALCYON_BOUNDARY_GUI_USER=$GUI_USER
export HALCYON_BOUNDARY_GUI_UID HALCYON_BOUNDARY_GUI_USER HALCYON_BOUNDARY_GUI_MODE
printf 'sweep-boundary-live: running on %s uid=%s mode=%s fixture=%s baseline=%s\n' \
    "$GUI_USER" "$GUI_UID" "$HALCYON_BOUNDARY_GUI_MODE" "$FIXTURE_ROOT" "${HALCYON_BOUNDARY_BASELINE:-working-tree}"
if [ "$GUI_UID" -gt 0 ] && [ "$GUI_UID" -ne "$(id -u)" ]; then
    /bin/launchctl asuser "$GUI_UID" "$BINARY" "$FIXTURE_ROOT" "$PREFIX" > "$PIPE" 2>&1 &
else
    "$BINARY" "$FIXTURE_ROOT" "$PREFIX" > "$PIPE" 2>&1 &
fi
RUNNER_PID=$!
RUNNER_STARTED=1
tee "$RAW" < "$PIPE"
if wait "$RUNNER_PID"; then
    RUN_STATUS=0
else
    RUN_STATUS=$?
fi
RUNNER_PID=

[ -f "$RAW" ] || fail 'runner did not produce a report'
[ ! -L "$REPORT" ] || fail "refusing symlinked report path: $REPORT"
REPORT_TMP="$REPORT.tmp.$$"
[ ! -e "$REPORT_TMP" ] && [ ! -L "$REPORT_TMP" ] || fail "refusing existing temporary report path: $REPORT_TMP"
cp "$RAW" "$REPORT_TMP"
chmod 600 "$REPORT_TMP"
mv -f "$REPORT_TMP" "$REPORT"
printf 'report_path=%s runner_exit=%s\n' "$REPORT" "$RUN_STATUS"
exit "$RUN_STATUS"
