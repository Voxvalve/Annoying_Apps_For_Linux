#!/usr/bin/env bash
# Builds build/wine-parts from the Wine version the tool uses, with patches/windows/
# (used by lib/windows.sh: Fusion and other programs):
#   winex11.so   Wine's X11 window driver (winex11-managed-tool-popups.patch)
#   ntdll.dll    Wine's core library, 64-bit (ntdll-hide-wine-exports.patch)
#   glcheck.exe  prints which OpenGL driver a prefix uses (tools/glcheck.c)
#
# Needs git, gcc, make, flex, bison, the MinGW cross-compilers and the X11,
# FreeType, OpenGL and Vulkan development files (see .github/workflows/release.yml).
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

WINE_VERSION="$(sed -n 's/^WINE_VERSION="\([^"]*\)".*/\1/p' lib/windows.sh | head -n1)"
[[ -n "$WINE_VERSION" ]] || { echo "WINE_VERSION not found" >&2; exit 1; }
ROOT="$PWD"
OUT="$PWD/build/wine-parts"; WORK="$PWD/build/wine-src-$WINE_VERSION"

echo "== Wine $WINE_VERSION source"
if [[ ! -d "$WORK/src/.git" ]]; then
    rm -rf "$WORK"; mkdir -p "$WORK"
    git clone -q --depth 1 --branch "wine-$WINE_VERSION" https://gitlab.winehq.org/wine/wine.git "$WORK/src" \
        || { rm -rf "$WORK/src"; git clone -q --depth 1 --branch "wine-$WINE_VERSION" https://github.com/wine-mirror/wine.git "$WORK/src"; }
fi
git -C "$WORK/src" checkout -q -- .
git -C "$WORK/src" apply "$ROOT"/patches/windows/*.patch

echo "== configure"
mkdir -p "$WORK/build"; cd "$WORK/build"
[[ -f Makefile ]] || ../src/configure --enable-archs=i386,x86_64 --disable-tests >configure.log 2>&1 || { tail -20 configure.log; exit 1; }
if grep -E "X11 driver won't be supported|Vulkan won't be supported|lib(Xcursor|Xi|Xrandr|Xfixes|Xcomposite|Xrender|Xinerama|Xxf86vm).*not found|OpenGL.*not found" configure.log; then
    echo "development files listed above are missing" >&2; exit 1
fi
echo "== build"
make -s -j"$(nproc)" dlls/winex11.drv/all dlls/ntdll/x86_64-windows/ntdll.dll
mkdir -p "$OUT"
cp dlls/winex11.drv/winex11.so "$OUT/winex11.so"
strip --strip-unneeded "$OUT/winex11.so"
cp dlls/ntdll/x86_64-windows/ntdll.dll "$OUT/ntdll.dll"
x86_64-w64-mingw32-strip --strip-debug "$OUT/ntdll.dll"
[[ "$(dd if="$OUT/ntdll.dll" bs=1 skip=64 count=16 2>/dev/null)" == "Wine builtin DLL" ]] || { echo "unexpected ntdll.dll header" >&2; exit 1; }
x86_64-w64-mingw32-gcc -O1 -s -o "$OUT/glcheck.exe" "$ROOT/tools/glcheck.c" -lopengl32 -lgdi32
cp "$ROOT"/patches/windows/*.patch "$OUT/"
cat >"$OUT/README.txt" <<EOT
winex11.so and ntdll.dll are built from Wine $WINE_VERSION (https://www.winehq.org, source:
https://gitlab.winehq.org/wine/wine/-/tree/wine-$WINE_VERSION) with
the .patch files next to this one, by build-wine-parts.sh of Annoying
Apps for Linux (https://github.com/Voxvalve/Annoying_Apps_For_Linux). Wine and these two files are licensed
under the GNU Lesser General Public License, version 2.1 or later.
EOT
ls -l "$OUT"
