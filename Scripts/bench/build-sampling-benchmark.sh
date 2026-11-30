#!/bin/bash
set -euo pipefail

# Use the same harness and toolchain with either a baseline or current Sources directory.
if [[ $# -ne 2 && $# -ne 4 ]]; then
    printf 'Usage: %s SOURCES_DIR OUTPUT_DIR [MODE ITERATIONS]\n' "$0" >&2
    exit 64
fi
script_dir=$(cd "$(dirname "$0")" && pwd)
src=$(cd "$1" && pwd)
mkdir -p "$2"
out=$(cd "$2" && pwd)
arch=$(uname -m)
sdk=$(xcrun --sdk macosx --show-sdk-path)
objects=()
for file in "$src/CSMC/"*.c "$src/CSMC/"*.cpp; do
    [[ -f "$file" ]] || continue
    object="$out/$(basename "$file").o"
    flags=()
    if [[ "$file" == *.cpp ]]; then flags=(-std=c++14); fi
    xcrun --sdk macosx clang ${flags[@]+"${flags[@]}"} -arch "$arch" -isysroot "$sdk" \
        -mmacosx-version-min=13.0 -O2 -I "$src/CSMC/include" -c "$file" -o "$object"
    objects+=("$object")
done
platform_sources=()
while IFS= read -r file; do
    platform_sources+=("$file")
done < <(find "$src/HalcyonPlatform" -type f -name '*.swift' | sort)
swift_flags=(-O -whole-module-optimization -swift-version 6 -target "$arch-apple-macos13.0" -sdk "$sdk" -package-name Halcyon -I "$src/CSMC/include" -I "$out")
xcrun swiftc "${swift_flags[@]}" -emit-library -emit-module -module-name HalcyonPlatform \
    -emit-module-path "$out/HalcyonPlatform.swiftmodule" "${platform_sources[@]}" "${objects[@]}" \
    -framework IOKit -framework CoreFoundation -framework Security -lc++ -o "$out/libHalcyonPlatform.dylib"
xcrun swiftc "${swift_flags[@]}" -parse-as-library "$script_dir/benchmark-sampling.swift" \
    -L "$out" -lHalcyonPlatform -o "$out/benchmark-sampling"
if [[ $# -eq 4 ]]; then
    "$out/benchmark-sampling" "$3" "$4"
fi
