# Sourced by build-dmg.sh and dmg-check.sh. Compiles the offscreen layout tool and wraps the
# private, Finder-invisible mounts both scripts use. Needs only the Xcode / Command Line Tools
# toolchain and hdiutil; nothing is installed or fetched.

DMG_RELEASE_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DMG_ROOT=$(CDPATH= cd -- "$DMG_RELEASE_DIR/../.." && pwd)

# dmg_compile_tool <output-binary>
dmg_compile_tool() {
    xcrun swiftc -O -parse-as-library -package-name Halcyon -module-name DMGLayout \
        -o "$1" \
        "$DMG_RELEASE_DIR/dmg-layout.swift" \
        "$DMG_RELEASE_DIR/dmg-ds-store.swift" \
        "$DMG_ROOT/Sources/Brand/BrandMark.swift"
}

# dmg_attach <image> <mount-point> <-readwrite|-readonly>
# -nobrowse keeps the volume out of Finder and the Desktop; the private mount point avoids any
# collision with a same-named volume under /Volumes.
dmg_attach() {
    mkdir -p "$2"
    hdiutil attach "$1" "$3" -nobrowse -noautoopen -noverify -mountpoint "$2" -quiet
}

# dmg_detach <mount-point>: the mount point must be a physical path (pwd -P), as mount(8) prints it.
# Retries briefly while Spotlight or fseventsd let go; never forces.
dmg_detach() {
    [ -d "$1" ] || return 0
    mount | grep -qF " on $1 (" || return 0
    attempt=0
    until hdiutil detach "$1" -quiet; do
        attempt=$((attempt + 1))
        [ "$attempt" -lt 5 ] || return 1
        sleep 1
    done
}
