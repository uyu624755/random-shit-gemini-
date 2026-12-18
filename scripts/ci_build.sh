#!/bin/bash
# Husk: build everything from a clean checkout to the IPA, in order.
#
# Runs on macOS with Xcode. Usage: ./scripts/ci_build.sh [output.ipa]
set -euo pipefail

HUSK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$HUSK_ROOT/build/Husk.ipa}"
cd "$HUSK_ROOT"

LOGS="$HUSK_ROOT/build/logs"
mkdir -p "$LOGS"

step() { printf '\n\033[1;34m##### %s\033[0m\n' "$*"; }

# ANGLE (WebKit) + libepoxy + virglrenderer are independent of the QEMU core
# chain. They only need the meson cross files that build_ios.sh writes at
# startup, so run them concurrently and cut the wall-clock time.
gpu_chain() {
    if [ ! -f "$HUSK_ROOT/build/ios-arm64/sysroot/lib/libANGLE-shared.dylib" ]; then
        step "ANGLE (EGL/GLES over Metal)"
        "$HUSK_ROOT/scripts/build_angle_ios.sh"
    fi

    local i
    for i in $(seq 1 180); do
        if [ -f "$HUSK_ROOT/build/ios-arm64/cross-darwin.meson" ] && [ -f "$HUSK_ROOT/build/ios-arm64/cross-ios.meson" ]; then
            break
        fi
        sleep 2
    done
    if [ ! -f "$HUSK_ROOT/build/ios-arm64/cross-darwin.meson" ]; then
        echo "timed out waiting for meson cross files from build_ios.sh" >&2
        exit 1
    fi
    cp "$HUSK_ROOT/build/ios-arm64/cross-darwin.meson" "$HUSK_ROOT/build/ios-arm64/cross-ios-darwin.meson"

    if [ ! -f "$HUSK_ROOT/build/ios-arm64/sysroot/lib/libvirglrenderer.a" ]; then
        step "libepoxy + virglrenderer"
        PKG_CONFIG_LIBDIR="$HUSK_ROOT/build/ios-arm64/sysroot/lib/pkgconfig:$HUSK_ROOT/build/ios-arm64/sysroot/share/pkgconfig" \
            "$HUSK_ROOT/scripts/build_gpu_ios.sh"
    fi
}

moltenvk_chain() {
    if [ ! -d "$HUSK_ROOT/build/ios-arm64/lib/MoltenVK.xcframework" ]; then
        step "MoltenVK (Vulkan over Metal, for Unreal Engine games)"
        "$HUSK_ROOT/scripts/build_moltenvk_ios.sh"
    fi
}

step "starting parallel chains: GPU stack, MoltenVK, Rust pairing"
( gpu_chain ) > "$LOGS/ci-gpu.log" 2>&1 &
PID_GPU=$!
( moltenvk_chain ) > "$LOGS/ci-moltenvk.log" 2>&1 &
PID_MOLTENVK=$!
"$HUSK_ROOT/scripts/build_rppairing_ios.sh" > "$LOGS/ci-rppairing.log" 2>&1 &
PID_RUST=$!

fail=0

step "core chain: sources, dependencies, QEMU, Husk integration"
if ! (
    set -euo pipefail
    "$HUSK_ROOT/scripts/fetch_sources.sh"
    "$HUSK_ROOT/scripts/build_ios.sh" libffi glib pixman libucontext libslirp qemu
    "$HUSK_ROOT/scripts/integrate_husk.sh"
    "$HUSK_ROOT/scripts/build_ios.sh" qemurebuild
) 2>&1 | tee "$LOGS/ci-core.log"; then
    echo "##### core chain failed (build/logs/ci-core.log)" >&2
    fail=1
fi

step "waiting for parallel chains"
for entry in "GPU:$PID_GPU:ci-gpu.log" "MoltenVK:$PID_MOLTENVK:ci-moltenvk.log" "Rust:$PID_RUST:ci-rppairing.log"; do
    name="${entry%%:*}"
    rest="${entry#*:}"
    pid="${rest%%:*}"
    logf="${rest#*:}"
    if ! wait "$pid"; then
        echo "##### $name chain failed (build/logs/$logf):" >&2
        tail -n 60 "$LOGS/$logf" >&2 || true
        fail=1
    else
        echo "##### $name chain ok"
    fi
done

if [ "$fail" -ne 0 ]; then
    echo "build chain failed; not packaging" >&2
    exit 1
fi

step "guest kernel + firmware"
"$HUSK_ROOT/scripts/fetch_phase0_guest.sh"

step "app + IPA"
mkdir -p "$(dirname "$OUT")"
"$HUSK_ROOT/scripts/package_ipa.sh" "$OUT"
"$HUSK_ROOT/scripts/package_ipa.sh" --trollstore "${OUT%.ipa}.tipa"
