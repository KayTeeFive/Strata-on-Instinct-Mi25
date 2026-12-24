#!/usr/bin/env bash
# The only place where the engine is compiled. Runs inside the container, from the Strata source root.
# Variables: BUILD_DIR (default build-900)  RELEASE=1 (portable CPU code, no tests)  CLEAN=1  JOBS (default 4)
set -euo pipefail

BUILD_DIR=${BUILD_DIR:-build-900}
RELEASE=${RELEASE:-0}
CLEAN=${CLEAN:-0}
JOBS=${JOBS:-4}

bc=$(find /usr/lib -name '*.bc' -path '*oclc_isa_version_900*' | head -1)
[ -n "$bc" ] || { echo "ERROR: device libs for gfx900 not found" >&2; exit 1; }

if [ "$CLEAN" = 1 ]; then rm -rf "$BUILD_DIR" .venv-900; fi

flags=(
    -DCMAKE_BUILD_TYPE=Release
    -DSTRATA_HIP_GFX906=ON                 # the compat layer, also used for gfx900
    -DCMAKE_HIP_ARCHITECTURES=gfx900
    -DCMAKE_HIP_COMPILER="$(hipconfig -l)/clang++"
    -DCMAKE_HIP_COMPILER_ROCM_ROOT=/usr
    -DCMAKE_HIP_FLAGS="--rocm-path=/usr --rocm-device-lib-path=$(dirname "$bc")"
)
if [ "$RELEASE" = 1 ]; then
    flags+=(
        -DSTRATA_PORTABLE=ON
        -DSTRATA_BUILD_TESTS=OFF
        "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-rpath,'\$ORIGIN' -Wl,--enable-new-dtags -Wl,--build-id=sha1"
    )
fi

cmake -S engine -B "$BUILD_DIR" -G Ninja "${flags[@]}"
ninja -C "$BUILD_DIR" -j "$JOBS" strata