#!/bin/bash
set -euo pipefail

# Use the same harness and toolchain with either a baseline or current Sources directory.
if [[ $# -ne 2 ]]; then
    printf 'Usage: %s SOURCES_DIR OUTPUT_DIR\n' "$0" >&2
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
swift_flags=(-O -whole-module-optimization -swift-version 6 -target "$arch-apple-macos13.0" -sdk "$sdk" -package-name Halcyon -I "$src/CSMC/include" -I "$out")
xcrun swiftc "${swift_flags[@]}" -emit-library -emit-module -module-name MistCore \
    -emit-module-path "$out/MistCore.swiftmodule" "$src/MistCore/"*.swift "${objects[@]}" \
    -framework IOKit -framework CoreFoundation -framework Security -lc++ -o "$out/libMistCore.dylib"
xcrun swiftc "${swift_flags[@]}" -parse-as-library "$script_dir/benchmark-sampling.swift" \
    -L "$out" -lMistCore -o "$out/benchmark-sampling"
