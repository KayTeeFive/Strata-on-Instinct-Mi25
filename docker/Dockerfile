FROM debian:forky
RUN apt-get update && apt-get install -y \
    hipcc libamdhip64-dev libhipblas-dev librocblas-dev rocminfo \
    cmake ninja-build git build-essential python3-venv
RUN v=$(hipconfig -l | grep -o 'llvm-[0-9]*' | cut -d- -f2) && test -n "$v" && \
    apt-get install -y clang-$v lld-$v libclang-rt-$v-dev rocm-device-libs-$v
RUN d=$(dirname "$(find /usr/lib -name hip-lang-config.cmake | head -1)") && \
    mkdir -p /usr/lib/cmake && { [ -e /usr/lib/cmake/hip-lang ] || ln -s "$d" /usr/lib/cmake/hip-lang; }
