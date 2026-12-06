#!/bin/sh
# 把仓库同步到另一台 Mac 上构建和测试，避免占满本机。
# 用法：
#   Scripts/dev/remote.sh swift build
#   Scripts/dev/remote.sh swift test --filter Sweep
#   Scripts/dev/remote.sh sh Scripts/dev/render-ui-snapshots.sh "$PWD/.omp/artifacts/ui"
# 环境变量：
#   HALCYON_REMOTE_HOST   SSH 主机，默认 mini
#   HALCYON_REMOTE_DIR    远端镜像目录（相对远端家目录），默认 Builds/Halcyon。并行的任务各用自己的目录。
#   HALCYON_REMOTE_MOUNT  远端挂载本机家目录的位置（相对远端家目录），默认 MacBook。
#                         以本机家目录开头的参数和 HALCYON_* 变量值会换成这个位置，输出直接写回本机。
#   HALCYON_REMOTE_SLOTS  同一主机最多同时跑几个远端命令，默认 3；其余排队。
# 同步跳过 .build、.git、.swiftpm、.omp/artifacts 和 dmg；远端用自己的 .build 增量构建。
# 同一镜像目录的同步加运行整段串行；不同目录最多 HALCYON_REMOTE_SLOTS 个并行。签名、公证和发布仍在本机做。
set -eu

if [ "$#" -eq 0 ]; then
    sed -n '2,14p' "$0"
    exit 2
fi
host=${HALCYON_REMOTE_HOST:-mini}
dir=${HALCYON_REMOTE_DIR:-Builds/Halcyon}
if [ -z "${HALCYON_REMOTE_LOCKED:-}" ]; then
    key=$(printf '%s:%s' "$host" "$dir" | cksum | cut -d' ' -f1)
    HALCYON_REMOTE_LOCKED=1 exec /usr/bin/lockf -k "/tmp/halcyon-remote-dir-$key.lock" sh "$0" "$@"
fi
if [ -z "${HALCYON_REMOTE_SLOT:-}" ]; then
    slots=${HALCYON_REMOTE_SLOTS:-3}
    while :; do
        slot=1
        while [ "$slot" -le "$slots" ]; do
            # lockf -t 0 以 75 表示该槽被占；命令本身的退出码原样返回。
            status=0
            HALCYON_REMOTE_SLOT=$slot /usr/bin/lockf -s -k -t 0 "/tmp/halcyon-remote-$host-slot-$slot.lock" \
                sh "$0" "$@" || status=$?
            [ "$status" -ne 75 ] && exit "$status"
            slot=$((slot + 1))
        done
        sleep 2
    done
fi

mount=${HALCYON_REMOTE_MOUNT:-MacBook}
root=$(cd "$(dirname "$0")/../.." && pwd -P)

quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

remote_home=$(ssh -o BatchMode=yes "$host" "mkdir -p $(quote "$dir") && printf '%s' \"\$HOME\"")

translate() {
    case "$1" in
        "$HOME"/*) printf '%s' "$remote_home/$mount/${1#"$HOME"/}" ;;
        *) printf '%s' "$1" ;;
    esac
}

rsync -a --delete --rsync-path=/usr/bin/rsync \
    --exclude=/.build/ --exclude=/.git/ --exclude=/.swiftpm/ --exclude=/.omp/artifacts/ \
    --exclude='*.dmg' --exclude=.DS_Store \
    "$root/" "$host:$dir/"

command="cd $(quote "$dir") && export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin && exec env"
for pair in $(env | sed -n 's/^\(HALCYON_[A-Z0-9_]*\)=.*/\1/p'); do
    case "$pair" in HALCYON_REMOTE_*) continue ;; esac
    eval "value=\${$pair}"
    command="$command $pair=$(quote "$(translate "$value")")"
done
for argument in "$@"; do
    command="$command $(quote "$(translate "$argument")")"
done

exec ssh -o BatchMode=yes "$host" "$command"
