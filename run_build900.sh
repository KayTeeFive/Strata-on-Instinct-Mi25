#!/usr/bin/env bash
# Prepare the Docker image and the patched sources, then compile with build900.sh.
# Variables (or .env): STRATA_VERSION  RELEASE=1  BUILD_DIR  CLEAN=1  JOBS
set -Eeuo pipefail

scriptdir="$(cd "$(dirname "$0")" && pwd)"

# Load .env defaults (variables already set on the command line are kept)
if [ -f "$scriptdir/.env" ]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
        [[ "$line" != *=* ]] && continue
        key="${line%%=*}"
        [[ -v "$key" ]] && continue
        eval "export $line"
    done < "$scriptdir/.env"
fi

FULL_IMAGE=strata900:forky
STRATA_VERSION=${STRATA_VERSION:-v0.2.41}
BUILD_DIR=${BUILD_DIR:-build-900}
RELEASE=${RELEASE:-0}
CLEAN=${CLEAN:-0}
JOBS=${JOBS:-4}
PATCH=../patches/gfx900-build.patch

cd "$scriptdir"

echo "=== Building Docker image ==="
docker build -t "$FULL_IMAGE" "$scriptdir/docker"

echo "=== Preparing Strata source ==="
if [ ! -d ./src ]; then
    git clone https://github.com/Niko1221/Strata.git ./src
    git -C src checkout "$STRATA_VERSION"
fi
# apply the patch unless it is already applied
if ! git -C src apply --reverse --check "$PATCH" 2>/dev/null; then
    git -C src apply "$PATCH"
fi
echo "Source: $(git -C src describe --tags --always)"

echo "=== Building Strata for gfx900 ($BUILD_DIR, RELEASE=$RELEASE) ==="
log=build900.log
status=0
docker run --rm \
    -v "$scriptdir/src":/src \
    -v "$scriptdir/build900.sh":/build900.sh:ro \
    -w /src \
    -e ROCM_PATH=/usr -e HIP_PATH=/usr \
    -e BUILD_DIR="$BUILD_DIR" -e RELEASE="$RELEASE" -e CLEAN="$CLEAN" -e JOBS="$JOBS" \
    "$FULL_IMAGE" bash /build900.sh 2>&1 | tee "$log" || status=$?

if [ "$status" != 0 ]; then
    echo "=== Build failed ===" >&2
    grep -E -A3 'error:|CMake Error|LLVM ERROR|ERROR:' "$log" | head -60 >&2 || true
    exit "$status"
fi
echo "=== Build finished ==="