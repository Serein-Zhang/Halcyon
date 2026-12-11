#!/bin/sh
# 用法：
#   render-ui-snapshots.sh [目录]            # 中文主界面、扩展与双语小组件快照
#   render-ui-snapshots.sh --lang en [目录]  # 英文主界面与扩展快照
#   render-ui-snapshots.sh --lang all [目录] # 分目录生成中英文主界面、扩展与双语小组件快照
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)

usage() {
    printf 'Usage: %s [directory] | --lang zh|en|all [directory]\n' "$0" >&2
}

language=zh
if [ "${1:-}" = "--lang" ]; then
    if [ "$#" -lt 2 ]; then
        usage
        exit 2
    fi
    language=$2
    shift 2
fi
case "$language" in
    zh|en|all) ;;
    *)
        usage
        exit 2
        ;;
esac
if [ "$#" -gt 1 ]; then
    usage
    exit 2
fi
directory=${1:-.build/ui-snapshots}
mkdir -p "$directory"
directory=$(cd "$directory" && pwd -P)

render_chinese() {
    output=$1
    mkdir -p "$output"
    HALCYON_UI_SNAPSHOT_LANGUAGE=zh-Hans \
        HALCYON_UI_SNAPSHOT_DIR="$output" \
        swift test --package-path "$root" --filter UISnapshotRenderer
    HALCYON_UI_SNAPSHOT_LANGUAGE=zh-Hans \
        HALCYON_EXTENSION_SNAPSHOT_DIR="$output" \
        swift test --package-path "$root" --filter ExtensionsSnapshotTests
}

render_english() {
    output=$1
    mkdir -p "$output"
    HALCYON_UI_SNAPSHOT_LANGUAGE=en \
        HALCYON_UI_SNAPSHOT_DIR="$output" \
        HALCYON_EXTENSION_SNAPSHOT_DIR="$output" \
        swift test --package-path "$root" --filter EnglishUISnapshots
}

case "$language" in
    zh)
        render_chinese "$directory"
        sh "$root/Tests/HalcyonWidgetSnapshots/render.sh" "$directory/widget"
        ;;
    en)
        render_english "$directory"
        ;;
    all)
        render_chinese "$directory/zh"
        render_english "$directory/en"
        sh "$root/Tests/HalcyonWidgetSnapshots/render.sh" "$directory/widget"
        ;;
esac
printf 'Snapshots: %s\n' "$directory"
