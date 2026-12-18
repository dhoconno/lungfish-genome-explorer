#!/bin/bash
# Build vg locally in a new directory. Never change an existing installation.
set -euo pipefail

if [[ $# != 1 || -z "$1" || "$1" =~ [[:space:]] ]]; then
    echo "Usage: $0 NEW_BUILD_DIRECTORY (no whitespace)" >&2
    exit 2
fi
if [[ $(uname -sm) != "Darwin arm64" ]]; then
    echo "Run this recipe from a native Apple Silicon shell." >&2
    exit 2
fi

recipe=$(cd "$(dirname "$0")" && pwd)
pixi=$(command -v pixi) || { echo "Install Pixi and put it on PATH." >&2; exit 2; }
jobs=${JOBS:-8}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo "JOBS must be a positive integer." >&2; exit 2; }
mkdir -- "$1"
cd "$1"
work=$PWD
if [[ "$work" =~ [[:space:]] ]]; then
    echo "The upstream Makefile requires a path without whitespace." >&2
    exit 2
fi
mkdir home logs tmp
cp "$recipe"/pixi.{toml,lock} .
archive=vg-v1.79.0.tar.gz
sha=610c6933195c9512d4b16f64e8ffbdd39dddc180b513ae4a623dc95158180b51
if [[ -n ${VG_ARCHIVE:-} ]]; then
    cp "$VG_ARCHIVE" "$archive"
else
    curl -q -fSL --retry 3 -o "$archive" "https://github.com/vgteam/vg/releases/download/v1.79.0/$archive"
fi
echo "$sha  $archive" | shasum -a 256 --check
tar xzf "$archive"

# Upstream prints the environment during the vcflib build. Pass only build settings.
clean=(env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$work/home" TMPDIR="$work/tmp/")
trap 'echo "Build failed. See $work/logs for details." >&2' ERR
"${clean[@]}" PIXI_CACHE_DIR="$work/cache" PIXI_HOME="$work/home/.pixi" \
    "$pixi" install --locked >logs/pixi.log 2>&1

prefix=$work/.pixi/envs/default
src=$work/vg-v1.79.0
# vg's macOS Makefile looks for OpenMP headers and Boost under HOMEBREW_PREFIX.
# Point it at the isolated Pixi environment. No Homebrew installation is needed.
echo "Building vg in $work. Follow logs/build.log for progress."
"${clean[@]}" PATH="$prefix/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    HOMEBREW_PREFIX="$prefix" PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig" \
    CMAKE_PREFIX_PATH="$prefix" CMAKE_POLICY_VERSION_MINIMUM=3.5 CMAKE_BUILD_PARALLEL_LEVEL="$jobs" \
    CC=clang CXX=clang++ CFLAGS="-O2 -g0" CXXFLAGS="-O2 -g0" \
    LDFLAGS="-Wl,-rpath,$prefix/lib -Wl,-rpath,$src/lib -Wl,-headerpad_max_install_names" \
    "$prefix/bin/make" -C "$src" -j"$jobs" >logs/build.log 2>&1
"${clean[@]}" /usr/bin/python3 "$recipe/package.py" "$work" >logs/package.log 2>&1
"${clean[@]}" /bin/bash "$recipe/smoke.sh" "$work" >logs/smoke.log 2>&1
tail -1 logs/smoke.log
echo "vg package ready in $work/dist"
