#!/bin/sh
set -eu

SCRIPT_DIR=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
ROOT=$(CDPATH='' cd -- "$SCRIPT_DIR/../.." && pwd)
FIXTURES="$SCRIPT_DIR/fixtures"
SPARKLE_ROOT="$ROOT/.build/artifacts/sparkle/Sparkle"
FRAMEWORK="$SPARKLE_ROOT/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
SIGN_UPDATE="$SPARKLE_ROOT/bin/sign_update"
GENERATE_APPCAST="$SPARKLE_ROOT/bin/generate_appcast"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/halcyon-sparkle-upgrade.XXXXXX")
SERVER_PID=
ACTIVE_APP_PID=
RELAUNCHED_APP_PID=
RESULT=0

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

# shellcheck disable=SC2329 # The EXIT trap invokes this function.
cleanup() {
    set +e
    if [ -n "$ACTIVE_APP_PID" ] && kill -0 "$ACTIVE_APP_PID" 2>/dev/null; then
        kill -TERM "$ACTIVE_APP_PID" 2>/dev/null
        wait "$ACTIVE_APP_PID" 2>/dev/null
    fi
    if [ -n "$RELAUNCHED_APP_PID" ] && kill -0 "$RELAUNCHED_APP_PID" 2>/dev/null; then
        kill -TERM "$RELAUNCHED_APP_PID" 2>/dev/null
        wait "$RELAUNCHED_APP_PID" 2>/dev/null
    fi
    if [ -n "$SERVER_PID" ] && kill -0 "$SERVER_PID" 2>/dev/null; then
        kill -TERM "$SERVER_PID" 2>/dev/null
        wait "$SERVER_PID" 2>/dev/null
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

[ "$(uname -s)" = Darwin ] || fail "此真实 Sparkle 安装烟测仅支持 macOS"
[ -x /usr/bin/python3 ] || fail "需要 macOS 自带的 /usr/bin/python3"
[ -x /usr/bin/codesign ] || fail "缺少 /usr/bin/codesign"
[ -x /usr/bin/curl ] || fail "缺少 /usr/bin/curl"
[ -d "$FRAMEWORK" ] || fail "未找到固定依赖的 Sparkle.framework：$FRAMEWORK；请先解析 Package.swift 中 Sparkle 2.10.1"
[ -x "$SIGN_UPDATE" ] || fail "未找到 Sparkle 2.10.1 sign_update：$SIGN_UPDATE"
[ -x "$GENERATE_APPCAST" ] || fail "未找到 Sparkle 2.10.1 generate_appcast：$GENERATE_APPCAST"

/usr/bin/python3 - "$ROOT/Package.resolved" "$FRAMEWORK/Versions/B/Resources/Info.plist" <<'PY'
import json
import plistlib
import sys

lock = json.load(open(sys.argv[1], encoding="utf-8"))
pins = [pin for pin in lock["pins"] if pin["identity"] == "sparkle"]
if len(pins) != 1 or pins[0]["state"].get("version") != "2.10.1":
    raise SystemExit("Package.resolved 未固定到唯一的 Sparkle 2.10.1")
with open(sys.argv[2], "rb") as handle:
    info = plistlib.load(handle)
if info.get("CFBundleShortVersionString") != "2.10.1":
    raise SystemExit(f"构建工件版本不是 Sparkle 2.10.1：{info.get('CFBundleShortVersionString')!r}")
print("Sparkle 版本：Package.resolved 与本机框架均为 2.10.1")
PY

mkdir -p "$WORK/home/keygen" "$WORK/http" "$WORK/home/valid" "$WORK/home/bad-signature"
KEYGEN="$WORK/generate-smoke-key"
PRIVATE_KEY="$WORK/temporary-ed25519-seed.base64"
PUBLIC_KEY="$WORK/temporary-ed25519-public.base64"
xcrun swiftc -O "$FIXTURES/generate-smoke-key.swift" -o "$KEYGEN"
"$KEYGEN" "$PRIVATE_KEY" "$PUBLIC_KEY"
chmod 600 "$PRIVATE_KEY"

PORT_FILE="$WORK/server.port"
/usr/bin/python3 "$FIXTURES/loopback-server.py" "$WORK/http" "$PORT_FILE" >"$WORK/server.log" 2>&1 &
SERVER_PID=$!
port_wait=0
while [ ! -s "$PORT_FILE" ] && [ "$port_wait" -lt 100 ]; do
    if ! kill -0 "$SERVER_PID" 2>/dev/null; then
        cat "$WORK/server.log" >&2
        fail "仅回环 HTTP 服务器未能启动"
    fi
    sleep 0.1
    port_wait=$((port_wait + 1))
done
[ -s "$PORT_FILE" ] || { cat "$WORK/server.log" >&2; fail "等待回环 HTTP 服务器超时"; }
PORT=$(cat "$PORT_FILE")
case "$PORT" in
    ''|*[!0-9]*) fail "回环 HTTP 服务器返回了无效端口：$PORT" ;;
esac
BASE_URL="http://127.0.0.1:$PORT"
/usr/bin/curl -fsS "$BASE_URL/" >/dev/null || fail "无法通过 127.0.0.1 访问临时 feed 服务"
printf '临时更新服务：%s（只绑定 127.0.0.1）\n' "$BASE_URL"

xcrun clang -fobjc-arc -O0 -g \
    -F "$(dirname -- "$FRAMEWORK")" \
    -framework AppKit -framework Sparkle \
    -Wl,-rpath,@executable_path/../Frameworks \
    "$FIXTURES/SparkleUpgradeSmoke.m" -o "$WORK/SparkleUpgradeSmoke"

build_app() {
    app_path=$1
    short_version=$2
    build_number=$3
    bundle_id=$4
    feed_url=$5
    state_path=$6

    mkdir -p "$app_path/Contents/MacOS" "$app_path/Contents/Frameworks" "$app_path/Contents/Resources"
    cp "$WORK/SparkleUpgradeSmoke" "$app_path/Contents/MacOS/SparkleUpgradeSmoke"
    ditto "$FRAMEWORK" "$app_path/Contents/Frameworks/Sparkle.framework"
    printf 'fixture-build=%s\n' "$build_number" > "$app_path/Contents/Resources/SmokeBuild.txt"
    /usr/bin/python3 - "$app_path/Contents/Info.plist" "$bundle_id" "$short_version" "$build_number" "$feed_url" "$state_path" "$PUBLIC_KEY" <<'PY'
import plistlib
import sys

path, bundle_id, version, build, feed_url, state_path, key_path = sys.argv[1:]
with open(key_path, encoding="ascii") as handle:
    public_key = handle.read().strip()
info = {
    "CFBundleDevelopmentRegion": "en",
    "CFBundleExecutable": "SparkleUpgradeSmoke",
    "CFBundleIdentifier": bundle_id,
    "CFBundleInfoDictionaryVersion": "6.0",
    "CFBundleName": "Sparkle Upgrade Smoke",
    "CFBundlePackageType": "APPL",
    "CFBundleShortVersionString": version,
    "CFBundleVersion": build,
    "LSMinimumSystemVersion": "13.0",
    "LSUIElement": True,
    "NSPrincipalClass": "NSApplication",
    "SmokeStatePath": state_path,
    "SUEnableAutomaticChecks": False,
    "SUEnableSystemProfiling": False,
    "SUFeedURL": feed_url,
    "SUPublicEDKey": public_key,
}
with open(path, "wb") as handle:
    plistlib.dump(info, handle, fmt=plistlib.FMT_XML, sort_keys=True)
PY
    /usr/bin/codesign --force --deep --sign - --timestamp=none "$app_path"
    /usr/bin/codesign --verify --deep --strict "$app_path"
}

build_case() {
    case_name=$1
    case_root="$WORK/$case_name"
    case_feed_dir="$WORK/http/$case_name"
    case_bundle_id="org.serein.halcyon.sparkle-smoke.$case_name.$(basename -- "$WORK" | tr -cd '[:alnum:]')"
    case_feed_url="$BASE_URL/$case_name/appcast.xml"
    case_events="$case_root/events.log"
    case_install="$case_root/install/SparkleSmoke.app"
    case_update="$case_root/update/SparkleSmoke.app"
    case_archive="$case_feed_dir/SparkleSmoke-2.zip"

    mkdir -p "$case_root/install" "$case_root/update" "$case_feed_dir"
    build_app "$case_install" 1.0.0 1 "$case_bundle_id" "$case_feed_url" "$case_events"
    build_app "$case_update" 2.0.0 2 "$case_bundle_id" "$case_feed_url" "$case_events"
    ditto -c -k --keepParent "$case_update" "$case_archive"
    HOME="$WORK/home/$case_name" "$GENERATE_APPCAST" \
        --ed-key-file "$PRIVATE_KEY" \
        --download-url-prefix "$BASE_URL/$case_name/" \
        --versions 2 "$case_feed_dir" >"$case_root/generate-appcast.log" 2>&1

    /usr/bin/python3 - "$case_feed_dir/appcast.xml" "$case_archive" <<'PY'
import pathlib
import sys
import xml.etree.ElementTree as ET

sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle"
feed_path = pathlib.Path(sys.argv[1])
archive_path = pathlib.Path(sys.argv[2])
root = ET.parse(feed_path).getroot()
items = root.findall("./channel/item")
if len(items) != 1:
    raise SystemExit(f"feed 应仅含一个更新条目，实际为 {len(items)}")
item = items[0]
enclosure = item.find("enclosure")
if enclosure is None:
    raise SystemExit("feed 缺少 enclosure")
version = enclosure.get(f"{{{sparkle}}}version") or item.findtext(f"{{{sparkle}}}version")
if version != "2":
    raise SystemExit("feed 未指向 build 2 更新包")
if not enclosure.get(f"{{{sparkle}}}edSignature"):
    raise SystemExit("feed 缺少 Sparkle EdDSA 包签名")
if int(enclosure.get("length", "-1")) != archive_path.stat().st_size:
    raise SystemExit("feed 包长度与 ZIP 实际长度不一致")
print(f"feed 已签名：version=2，ZIP={archive_path.stat().st_size} bytes")
PY
}

build_case valid
build_case bad-signature

VALID_ZIP="$WORK/http/valid/SparkleSmoke-2.zip"
VALID_FEED="$WORK/http/valid/appcast.xml"
BAD_ZIP="$WORK/http/bad-signature/SparkleSmoke-2.zip"
BAD_FEED="$WORK/http/bad-signature/appcast.xml"
GOOD_SIGNATURE=$(/usr/bin/python3 - "$VALID_FEED" <<'PY'
import sys
import xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
print(root.find("./channel/item/enclosure").get("{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"))
PY
)

"$SIGN_UPDATE" --verify --ed-key-file "$PRIVATE_KEY" "$VALID_ZIP" "$GOOD_SIGNATURE" >"$WORK/signature-valid.log" 2>&1
printf 'PASS: Sparkle 2.10.1 sign_update 验证有效 Ed25519 包\n'

/usr/bin/python3 - "$BAD_FEED" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
xml = path.read_text(encoding="utf-8")
pattern = re.compile(r'(sparkle:edSignature\s*=\s*")([^"]+)(")')
match = pattern.search(xml)
if match is None:
    raise SystemExit("无法定位 bad-signature feed 的 EdDSA enclosure 签名")
signature = match.group(2)
replacement = ("B" if signature[0] == "A" else "A") + signature[1:]
path.write_text(xml[:match.start(2)] + replacement + xml[match.end(2):], encoding="utf-8")
PY
BAD_SIGNATURE=$(/usr/bin/python3 - "$BAD_FEED" <<'PY'
import sys
import xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
print(root.find("./channel/item/enclosure").get("{http://www.andymatuschak.org/xml-namespaces/sparkle}edSignature"))
PY
)
if "$SIGN_UPDATE" --verify --ed-key-file "$PRIVATE_KEY" "$BAD_ZIP" "$BAD_SIGNATURE" >"$WORK/signature-invalid.log" 2>&1; then
    printf 'FAIL: sign_update 接受了被篡改的 EdDSA 签名\n' >&2
    RESULT=1
else
    printf 'PASS: sign_update 拒绝被篡改的 EdDSA 签名\n'
fi

run_case() {
    case_name=$1
    expectation=$2
    case_root="$WORK/$case_name"
    case_app="$case_root/install/SparkleSmoke.app"
    case_events="$case_root/events.log"
    case_log="$case_root/app.log"

    HOME="$WORK/home/$case_name" "$case_app/Contents/MacOS/SparkleUpgradeSmoke" >"$case_log" 2>&1 &
    ACTIVE_APP_PID=$!
    elapsed=0
    complete=0
    while [ "$elapsed" -lt 120 ]; do
        if [ "$expectation" = success ] && grep -q 'restarted-from-installed-build-2' "$case_events" 2>/dev/null; then
            complete=1
            break
        fi
        if [ "$expectation" = reject ] && grep -q 'update-failure' "$case_events" 2>/dev/null; then
            complete=1
            break
        fi
        if ! kill -0 "$ACTIVE_APP_PID" 2>/dev/null && [ "$elapsed" -gt 10 ]; then
            # A relaunch is a separate process, so continue waiting for its launch marker.
            :
        fi
        sleep 1
        elapsed=$((elapsed + 1))
    done
    if [ "$complete" -eq 1 ]; then
        terminate_build=1
        [ "$expectation" != success ] || terminate_build=2
        exit_wait=0
        while ! grep -q "terminate build=$terminate_build" "$case_events" 2>/dev/null && [ "$exit_wait" -lt 50 ]; do
            sleep 0.1
            exit_wait=$((exit_wait + 1))
        done
    fi


    if [ "$expectation" = success ]; then
        if [ "$complete" -eq 1 ] && grep -q 'terminate build=2' "$case_events" && \
            grep -q 'GET /valid/SparkleSmoke-2.zip .* 200' "$WORK/server.log"; then
            version=$(/usr/bin/python3 - "$case_app/Contents/Info.plist" <<'PY'
import plistlib
import sys
with open(sys.argv[1], "rb") as handle:
    print(plistlib.load(handle)["CFBundleVersion"])
PY
)
            marker=$(cat "$case_app/Contents/Resources/SmokeBuild.txt")
            if [ "$version" = 2 ] && [ "$marker" = fixture-build=2 ] && \
                grep -q 'launch build=1' "$case_events" && grep -q 'launch build=2' "$case_events"; then
                printf 'PASS: Sparkle 真正替换并重启应用；Info.plist build=%s，资源标记=%s\n' "$version" "$marker"
            else
                printf 'FAIL: 重启后版本文件不符（build=%s，资源=%s）\n' "$version" "$marker" >&2
                RESULT=1
            fi
        else
            printf 'FAIL: Sparkle 本机有效包未完成替换和重启\n' >&2
            RESULT=1
        fi
    else
        version=$(/usr/bin/python3 - "$case_app/Contents/Info.plist" <<'PY'
import plistlib
import sys
with open(sys.argv[1], "rb") as handle:
    print(plistlib.load(handle)["CFBundleVersion"])
PY
)
        marker=$(cat "$case_app/Contents/Resources/SmokeBuild.txt")
        if [ "$complete" -eq 1 ] && [ "$version" = 1 ] && [ "$marker" = fixture-build=1 ] && \
            grep -q 'update-found' "$case_events" && \
            grep -q 'GET /bad-signature/SparkleSmoke-2.zip .* 200' "$WORK/server.log"; then
            printf 'PASS: Sparkle 实际下载后拒绝错误 EdDSA 签名；旧应用仍为 build=1\n'
        else
            printf 'FAIL: Sparkle 未能证明已下载错误签名包并保持旧应用\n' >&2
            RESULT=1
        fi
    fi

    if [ -f "$case_events" ]; then
        printf '%s\n' "--- $case_name lifecycle evidence ---"
        grep -E '^(launch|restarted|update-found|download-started|extraction-started|install-and-relaunch|installer-started|update-failure|delegate-abort|delegate-cycle-error|terminate)' "$case_events" || true
    fi
    if [ -n "$ACTIVE_APP_PID" ] && kill -0 "$ACTIVE_APP_PID" 2>/dev/null; then
        kill -TERM "$ACTIVE_APP_PID" 2>/dev/null || true
        wait "$ACTIVE_APP_PID" 2>/dev/null || true
    fi
    ACTIVE_APP_PID=
    if [ -f "$case_events" ]; then
        RELAUNCHED_APP_PID=$(/usr/bin/python3 - "$case_events" <<'PY'
import re
import sys
try:
    text = open(sys.argv[1], encoding="utf-8").read()
except FileNotFoundError:
    text = ""
match = re.search(r"launch build=2 pid=(\d+)", text)
if match:
    print(match.group(1))
PY
)
        if [ -n "$RELAUNCHED_APP_PID" ] && kill -0 "$RELAUNCHED_APP_PID" 2>/dev/null; then
            kill -TERM "$RELAUNCHED_APP_PID" 2>/dev/null || true
            wait "$RELAUNCHED_APP_PID" 2>/dev/null || true
        fi
    fi
    RELAUNCHED_APP_PID=
}

run_case valid success
run_case bad-signature reject

printf '%s\n' '--- temporary loopback request evidence ---'
grep -E 'GET /(valid|bad-signature)/(appcast\.xml|SparkleSmoke-2\.zip).* 200' "$WORK/server.log" || true
if [ "$RESULT" -eq 0 ]; then
    printf 'PASS: 所有本机 Sparkle 升级与签名拒绝断言通过；临时 app、私钥、feed 与日志将清理。\n'
else
    printf 'FAIL: 有运行期断言未通过；检查上面的 app 生命周期记录和 Sparkle 日志。\n' >&2
fi
exit "$RESULT"
