#!/bin/sh
# 把仓库同步到另一台 Mac 上构建和测试，避免占满本机。
# 用法：
#   Scripts/dev/remote.sh swift build
#   Scripts/dev/remote.sh swift test --filter Sweep
#   Scripts/dev/remote.sh sh Scripts/dev/render-ui-snapshots.sh "$PWD/.omp/artifacts/ui"
# 环境变量：
#   HALCYON_REMOTE_HOST   SSH 主机，默认 mini
#   HALCYON_REMOTE_DIR    远端镜像目录（相对远端家目录），默认 Builds/Halcyon
#   HALCYON_REMOTE_MOUNT  远端挂载本机家目录的位置（相对远端家目录），默认 MacBook。
#                         以本机家目录开头的参数和 HALCYON_* 变量值会换成这个位置，输出直接写回本机。
# 同步跳过 .build、.git、.swiftpm、.omp/artifacts 和 dmg；远端用自己的 .build 增量构建。
# 同步加运行整段串行：同一时刻只有一个远端命令，其余排队。签名、公证和发布仍在本机做。
set -eu

if [ "$#" -eq 0 ]; then
    sed -n '2,13p' "$0"
    exit 2
fi
if [ -z "${HALCYON_REMOTE_LOCKED:-}" ]; then
    HALCYON_REMOTE_LOCKED=1 exec /usr/bin/lockf -k /tmp/halcyon-remote.lock sh "$0" "$@"
fi

host=${HALCYON_REMOTE_HOST:-mini}
dir=${HALCYON_REMOTE_DIR:-Builds/Halcyon}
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
