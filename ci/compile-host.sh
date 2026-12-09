#!/usr/bin/env bash
# Native host build probe for location-hal-qcom. This does not use a Yocto SDK.
set -euo pipefail

mode=probe
if [[ "${1:-}" == "--full" ]]; then
    mode=full
elif [[ "${1:-}" == "--dry-run" ]]; then
    mode=dry-run
elif [[ $# -ne 0 ]]; then
    echo "Usage: $0 [--dry-run|--full]" >&2
    exit 2
fi

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
out_dir="${HOST_BUILD_DIR:-$repo_root/out/host}"
src_dir="$out_dir/src"
build_dir="$out_dir/build"
stage_dir="$out_dir/stage"

required_commands=(autoreconf automake libtoolize pkg-config gcc g++ make rsync)
missing_commands=()
for command in "${required_commands[@]}"; do
    command -v "$command" >/dev/null 2>&1 || missing_commands+=("$command")
done

required_packages=(glib-2.0 gthread-2.0 libxml-2.0 sqlite3)
missing_packages=()
for package in "${required_packages[@]}"; do
    pkg-config --exists "$package" 2>/dev/null || missing_packages+=("$package")
done

echo "Host compiler: $(g++ --version 2>/dev/null | head -n 1 || echo unavailable)"
echo "Build mode: $mode"
echo "Repository: $repo_root"
echo "Autotools input: $repo_root/configure.ac"
echo "C/C++ sources: $(find "$repo_root" -path "$repo_root/.git" -prune -o -path "$repo_root/out" -prune -o \( -name '*.c' -o -name '*.cpp' \) -type f -print | wc -l)"

if [[ "$mode" == dry-run ]]; then
    cat <<EOF

Would run:
  rsync working tree to $src_dir
  autoreconf --install --force in the copied tree
  $src_dir/configure --prefix=/usr --with-glib (with GLib string compatibility flags)
  make -C $build_dir/utils/base_util/src V=1 libloc_base_util.la

Required Ubuntu packages:
  build-essential autoconf automake libtool pkg-config rsync
  libglib2.0-dev libxml2-dev libsqlite3-dev
EOF
    exit 0
fi

if ((${#missing_commands[@]})); then
    printf 'Missing build tools: %s\n' "${missing_commands[*]}" >&2
    echo "Ubuntu: sudo apt-get install build-essential autoconf automake libtool pkg-config rsync" >&2
    exit 1
fi

if ((${#missing_packages[@]})); then
    printf 'Missing pkg-config dependencies: %s\n' "${missing_packages[*]}" >&2
    echo "Ubuntu: sudo apt-get install libglib2.0-dev libxml2-dev libsqlite3-dev" >&2
    exit 1
fi

# Use GLib string functions for this native host build.
host_cxxflags="$(pkg-config --cflags glib-2.0)${CXXFLAGS:+ $CXXFLAGS} -Dstrlcpy=g_strlcpy -Dstrlcat=g_strlcat -include glib.h"

rm -rf "$out_dir"
mkdir -p "$src_dir" "$build_dir" "$stage_dir"
rsync -a --delete \
    --exclude .git \
    --exclude out \
    --exclude '*.o' \
    --exclude '*.lo' \
    "$repo_root/" "$src_dir/"

(
    cd "$src_dir"
    autoreconf --install --force
)

(
    cd "$build_dir"
    "$src_dir/configure" \
        --prefix=/usr \
        --with-glib \
        CXXFLAGS="$host_cxxflags"
)

if [[ "$mode" == probe ]]; then
    echo "Compiling probe target: libloc_base_util.la"
    make -C "$build_dir/utils/base_util/src" V=1 libloc_base_util.la
else
    echo "Compiling all HAL targets"
    make -C "$build_dir" V=1 -j"${BUILD_JOBS:-2}"
    make -C "$build_dir" DESTDIR="$stage_dir" install
fi

echo "Host build completed. Output: $out_dir"
