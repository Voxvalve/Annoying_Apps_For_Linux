#!/usr/bin/env bash
# Builds dist/Annoying-Apps-For-Linux-x86_64.AppImage (+ .sha256)
#
#   ./build-appimage.sh            # version taken from the script
#   ./build-appimage.sh 1.2.0      # stamp a specific version (CI passes the git tag)
#
# Needs: mksquashfs (squashfs-tools), curl, and the patched Wine files in
# build/wine-parts and build/wine-dlls (run ./build-wine-parts.sh and
# ./build-wine-dlls.sh first; CI does).
# The AppImage is assembled the documented way: the official type-2 runtime
# followed by a squashfs image of the AppDir. Nothing downloaded is executed.

set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

SCRIPT="annoying-apps.sh"
ASSET="Annoying-Apps-For-Linux-x86_64.AppImage"
RUNTIME_URL="https://github.com/AppImage/type2-runtime/releases/download/continuous/runtime-x86_64"
BUILD="build"
DIST="dist"

die() { echo "error: $*" >&2; exit 1; }
for t in mksquashfs curl sha256sum; do
    command -v "$t" >/dev/null || die "'$t' is required (install squashfs-tools / curl)"
done

VERSION="${1:-}"
if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    VERSION="$(sed -n 's/^TOOL_VERSION="\([^"]*\)".*/\1/p' "$SCRIPT" | head -n1)"
fi
[[ -n "$VERSION" ]] || die "couldn't determine version"
echo "Building $ASSET version $VERSION"

rm -rf "$BUILD/AppDir" "$BUILD/app.squashfs" "$DIST"
mkdir -p "$BUILD/AppDir" "$DIST"

# The program, with the version stamped in. AppRun is what the AppImage starts.
sed "s/^TOOL_VERSION=\"[^\"]*\"/TOOL_VERSION=\"$VERSION\"/" "$SCRIPT" >"$BUILD/AppDir/$SCRIPT"
chmod 755 "$BUILD/AppDir/$SCRIPT"
grep -q "^TOOL_VERSION=\"$VERSION\"" "$BUILD/AppDir/$SCRIPT" || die "version stamping failed"
ln -s "$SCRIPT" "$BUILD/AppDir/AppRun"
cp -r lib winfiles.py licenses "$BUILD/AppDir/"

# The patched Wine files: for Fusion and other programs, and for Design Space's helpers
for f in winex11.so ntdll.dll glcheck.exe README.txt; do
    [[ -s "$BUILD/wine-parts/$f" ]] || die "missing $BUILD/wine-parts/$f: run ./build-wine-parts.sh first"
done
for f in {x86,x64}/{propsys,windows.devices.enumeration,gdiplus}.dll README.txt; do
    [[ -s "$BUILD/wine-dlls/$f" ]] || die "missing $BUILD/wine-dlls/$f: run ./build-wine-dlls.sh first"
done
cp -r "$BUILD/wine-parts" "$BUILD/wine-dlls" "$BUILD/AppDir/"

mkdir "$BUILD/AppDir/assets"
cp assets/icon.png "$BUILD/AppDir/assets/"
cp assets/icon.png "$BUILD/AppDir/annoying-apps-for-linux.png"
ln -s annoying-apps-for-linux.png "$BUILD/AppDir/.DirIcon"
cat >"$BUILD/AppDir/annoying-apps-for-linux.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=Annoying Apps for Linux
Comment=Cricut Design Space, Autodesk Fusion and other Windows programs (unofficial)
Exec=AppRun
Icon=annoying-apps-for-linux
Terminal=false
Categories=Utility;
EOF

if [[ ! -s "$BUILD/runtime-x86_64" ]]; then
    echo "Fetching AppImage runtime"
    curl -fsSL -o "$BUILD/runtime-x86_64" "$RUNTIME_URL"
fi
[[ "$(head -c 4 "$BUILD/runtime-x86_64" | od -An -c | tr -d ' \n')" == "177ELF" ]] || die "runtime download is not an ELF file"

mksquashfs "$BUILD/AppDir" "$BUILD/app.squashfs" -root-owned -noappend -comp zstd -quiet
cat "$BUILD/runtime-x86_64" "$BUILD/app.squashfs" >"$DIST/$ASSET"
chmod 755 "$DIST/$ASSET"
(cd "$DIST" && sha256sum "$ASSET" >"$ASSET.sha256")

echo "Done:"
ls -l "$DIST"
cat "$DIST/$ASSET.sha256"
