#!/usr/bin/env bash
# Builds the three fixed Wine parts that Cricut Design Space's helper programs
# need (see patches/cricut/wine-design-space-helpers.patch) for 32- and 64-bit Windows
# programs, from the same Wine version the manager runs Design Space on.
#
#   ./build-wine-dlls.sh            -> build/wine-dlls/{x86,x64}/*.dll + README.txt
#
# Needs: git, gcc, make, flex, bison, and the MinGW cross-compilers
# (Ubuntu: gcc-mingw-w64-i686 gcc-mingw-w64-x86-64). Takes a few minutes.
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

WINE_VERSION="$(sed -n 's/^WINE_VERSION="\([0-9.]*\)".*/\1/p' lib/cricut.sh | head -n1)"
[[ -n "$WINE_VERSION" ]] || { echo "WINE_VERSION not found in lib/cricut.sh" >&2; exit 1; }
PATCH="$PWD/patches/cricut/wine-design-space-helpers.patch"
DLLS=(propsys windows.devices.enumeration gdiplus)
OUT="$PWD/build/wine-dlls"
WORK="$PWD/build/wine-src-$WINE_VERSION"
JOBS="$(nproc 2>/dev/null || echo 2)"

echo "== Wine $WINE_VERSION source"
if [[ ! -d "$WORK/src/.git" ]]; then
    rm -rf "$WORK"; mkdir -p "$WORK"
    git clone -q --depth 1 --branch "wine-$WINE_VERSION" https://gitlab.winehq.org/wine/wine.git "$WORK/src" \
        || { rm -rf "$WORK/src"; git clone -q --depth 1 --branch "wine-$WINE_VERSION" https://github.com/wine-mirror/wine.git "$WORK/src"; }
fi
git -C "$WORK/src" checkout -q -- .
git -C "$WORK/src" apply "$PATCH"

echo "== configure (only what these DLLs need)"
mkdir -p "$WORK/build"
cd "$WORK/build"
if [[ ! -f Makefile ]]; then
    ../src/configure -q --enable-archs=i386,x86_64 --disable-tests \
        --without-x --without-freetype --without-wayland --without-vulkan --without-gstreamer \
        --without-pulse --without-alsa --without-oss --without-cups --without-sane --without-gphoto \
        --without-v4l2 --without-usb --without-pcap --without-krb5 --without-gssapi --without-netapi \
        --without-opencl --without-dbus --without-udev --without-unwind --without-capi --without-inotify \
        --without-fontconfig --without-gnutls --without-sdl --without-ffmpeg
fi

echo "== build"
targets=(); for d in "${DLLS[@]}"; do targets+=("dlls/$d/all"); done
make -s -j"$JOBS" "${targets[@]}"

echo "== collect"
rm -rf "$OUT"; mkdir -p "$OUT/x86" "$OUT/x64"
for d in "${DLLS[@]}"; do
    cp "dlls/$d/i386-windows/$d.dll"   "$OUT/x86/"
    cp "dlls/$d/x86_64-windows/$d.dll" "$OUT/x64/"
done
i686-w64-mingw32-strip --strip-debug "$OUT"/x86/*.dll
x86_64-w64-mingw32-strip --strip-debug "$OUT"/x64/*.dll

# Wine recognizes its own builds of a DLL by the text "Wine builtin DLL" in the
# file header, and then loads the copy from its own installation instead. These
# copies are meant to be loaded from the Wine prefix (as "native" DLLs, the
# usual Wine way of using a different DLL), so they get a different text there.
for f in "$OUT"/x86/*.dll "$OUT"/x64/*.dll; do
    [[ "$(dd if="$f" bs=1 skip=64 count=16 2>/dev/null)" == "Wine builtin DLL" ]] \
        || { echo "Unexpected header in $f" >&2; exit 1; }
    printf 'Wine-based fixed' | dd of="$f" bs=1 seek=64 conv=notrunc status=none
done

cat >"$OUT/README.txt" <<EOF
These DLLs are built from Wine $WINE_VERSION (https://www.winehq.org, source:
https://gitlab.winehq.org/wine/wine/-/tree/wine-$WINE_VERSION) with the patch
wine-design-space-helpers.patch from Annoying Apps for Linux
(https://github.com/Voxvalve/Annoying_Apps_For_Linux, folder patches/cricut/), using
build-wine-dlls.sh from the same project.

Wine and these DLLs are licensed under the GNU Lesser General Public License
version 2.1 or later; the patch is included next to this file.

Annoying Apps for Linux loads them only for Cricut Design Space's helper programs:
x86/ for 32-bit programs, x64/ for 64-bit programs.
EOF
cp "$PATCH" "$OUT/"
( cd "$OUT" && sha256sum x86/*.dll x64/*.dll > SHA256SUMS )
echo "== done: $OUT"
cat "$OUT/SHA256SUMS"
