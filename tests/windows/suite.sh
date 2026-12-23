#!/usr/bin/env bash
# Tests for the general installer, Autodesk Fusion, the main menu, and moving in
# from the older tools (lib/windows.sh, fusion.sh, move-in.sh). Real Wine and real little Windows installers;
# dialogs, downloads, sudo and Microsoft/Autodesk installers are stand-ins.
#
#   AAL_TEST_WINE=/path/to/wine bash tests/windows/suite.sh   (as a normal user)
#
# The Wine folder is an unpacked portable build, such as the one the tool downloads.
# Needs: xvfb, xdotool, mingw-w64 (x86_64), nsis, wixl, zip, python3, desktop-file-utils
set -u
ROOT="$(cd "$(dirname "$(readlink -f "$0")")/../.." && pwd)"
T="$ROOT/annoying-apps.sh"
W="$(mktemp -d /tmp/aal-suite.XXXXXX)"
export HOME="$W/home" XDG_DATA_HOME="$W/home/.local/share" XDG_CONFIG_HOME="$W/home/.config" AAL_CALLS="$W/calls" AAL_ANS="$W/answers"
unset WINEPREFIX XDG_CURRENT_DESKTOP KDE_FULL_SESSION APPIMAGE APPDIR
export USER="${USER:-$(id -un)}" LANG=C.UTF-8
mkdir -p "$HOME/Desktop" "$HOME/Downloads" "$HOME/Documents" "$W/stub" "$W/files" "$XDG_CONFIG_HOME"
D="$XDG_DATA_HOME/annoying-apps-for-linux"; APPSD="$XDG_DATA_HOME/applications"
PASS=0; FAIL=0; T0=$SECONDS
stage() { echo "[$((SECONDS - T0)) s] $*"; }
ok()  { if [[ "$2" == "$3" ]]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); printf 'FAIL %s\n   got:  %s\n   want: %s\n' "$1" "$2" "$3"; fi; }
yes_(){ if eval "$2"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL $1: $2"; fi; }
no_() { if eval "$2"; then FAIL=$((FAIL+1)); echo "FAIL $1 (should be false): $2"; else PASS=$((PASS+1)); fi; }

if [[ -z "${DISPLAY:-}" ]]; then
    Xvfb :87 -screen 0 1280x800x24 >/dev/null 2>&1 & XPID=$!
    export DISPLAY=:87; sleep 1
fi
trap 'kill ${XPID:-} 2>/dev/null; pkill -u "$(id -u)" -f "$W" 2>/dev/null; [[ -n "${KEEP:-}" ]] && echo "kept: $W" || rm -rf "$W"' EXIT

# ------------------------------------------------------------ files to install
cp "$ROOT"/tests/windows/* "$W/files/" 2>/dev/null; cd "$W/files" || exit 1
python3 - <<'PY'
import struct, zlib          # a 48x48 icon, stored as PNG inside an .ico
w = h = 48
raw = b"".join(b"\0" + b"\x2a\x7f\xb8\xff" * w for _ in range(h))
c = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
p = b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + c(b"IDAT", zlib.compress(raw)) + c(b"IEND", b"")
bmp = struct.pack("<IiiHHIIiiII", 40, 16, 32, 1, 24, 0, 0, 0, 0, 0, 0) + b"\x10\x20\xf0" * 256 + b"\0" * 64
open("demo.ico", "wb").write(struct.pack("<HHH", 0, 1, 2) + struct.pack("<BBBBHHII", w, h, 0, 0, 1, 32, len(p), 38)
    + struct.pack("<BBBBHHII", 16, 16, 0, 0, 1, 24, len(bmp), 38 + len(p)) + p + bmp)
open("small.ico", "wb").write(struct.pack("<HHH", 0, 1, 1) + struct.pack("<BBBBHHII", 16, 16, 0, 0, 1, 24, len(bmp), 22) + bmp)
PY
{ x86_64-w64-mingw32-windres app.rc -O coff -o app.res && x86_64-w64-mingw32-gcc -mwindows -O1 -s -o DemoNotes.exe app.c app.res \
  && makensis -V1 demo.nsi && wixl -o demo-sheets-1.2.0.msi demo.wxs && x86_64-w64-mingw32-gcc -mwindows -s -o fake.exe fakefusion.c; } >"$W/build.log" 2>&1 \
  || { cat "$W/build.log"; echo "couldn't build the test installers"; exit 1; }
mkdir -p "z/Tiny Tool" && cp DemoNotes.exe "z/Tiny Tool/TinyTool.exe" && (cd z && zip -qr ../TinyTool-1.0-portable.zip .)
SETUP="$HOME/Downloads/Demo-Notes-Setup-2.5.0-x64.exe"; cp Demo-Notes-Setup-2.5.0-x64.exe "$SETUP"

# --------------------------------------------------------------- stand-ins
cp zenity-stub.sh "$W/stub/zenity"
mkdir -p "$W/rt/w/bin" "$W/rt/w/lib/wine/x86_64-windows" "$W/rt/w/lib/wine/i386-windows" "$W/dl/dxvk/x64" "$W/dl/dxvk/x32"
WT="${AAL_TEST_WINE:?set AAL_TEST_WINE to a Wine folder (with bin/ and lib/) that also runs 32-bit programs}"
for d in d3d8 d3d9 d3d10core d3d11 dxgi; do for a in x86_64 i386; do cp "$WT/lib/wine/$a-windows/$d.dll" "$W/rt/w/lib/wine/$a-windows/" 2>/dev/null; done; done
for x in wine wineserver; do printf '#!/bin/sh\nexec "%s" "$@"\n' "$WT/bin/$x" >"$W/rt/w/bin/$x"; done; chmod +x "$W/rt/w/bin/"*
tar -cJf "$W/dl/wine.tar.xz" -C "$W/rt" w
for d in d3d8 d3d9 d3d10core d3d11 dxgi; do echo "dxvk64 $d" >"$W/dl/dxvk/x64/$d.dll"; echo "dxvk32 $d" >"$W/dl/dxvk/x32/$d.dll"; done
tar -czf "$W/dl/dxvk.tar.gz" -C "$W/dl" dxvk
printf 'echo "TRICKS $*" >>"%s"\ncase "$*" in *msxml4*) exit 1;; esac\n' "$W/calls" >"$W/dl/winetricks"
sum() { sha256sum "$1" | cut -d' ' -f1; }
cat >"$W/pins" <<P
WINE_URL=https://x.invalid/wine.tar.xz; WINE_SHA256=$(sum "$W/dl/wine.tar.xz")
MONO_URL=https://x.invalid/mono.msi; MONO_SHA256=0
DXVK_URL=https://x.invalid/dxvk.tar.gz; DXVK_SHA256=$(sum "$W/dl/dxvk.tar.gz")
TRICKS_URL=https://x.invalid/winetricks; TRICKS_SHA256=$(sum "$W/dl/winetricks")
P
export AAL_TEST_PINS="$W/pins" AAL_FUSION_STALL=60 AAL_FUSION_SETTLE=3 AAL_FUSION_POLL=1 AAL_LINKS_DELAY=0 AAL_NVIDIA_PROC=/nonexistent
cat >"$W/stub/curl" <<C
#!/bin/bash
out=""; url=""; head=0
while (( \$# )); do case "\$1" in -o) out="\$2"; shift;; -*I*) head=1;; http*) url="\$1";; --max-time|--retry|--connect-timeout|-w) shift;; esac; shift; done
echo "CURL \$url" >>"$W/calls"
[[ -e "$W/offline" ]] && exit 6
f="$W/dl/\${url##*/}"
case "\$url" in *linkid=2124701) f="$W/files/fake.exe";; *Fusion%20Admin*) f="$W/files/fake.exe";; esac
[[ -f "\$f" ]] || exit 22
if (( head )); then echo "content-length: \$(stat -c%s "\$f")"; exit 0; fi
cp "\$f" "\$out"; mkdir -p "\$(dirname "\$out")"; cp "$W/files/DemoNotes.exe" "\$(dirname "\$out")/payload.exe"
C
cat >"$W/stub/xdg-mime" <<C
#!/bin/bash
echo "MIME \$*" >>"$W/calls"
[[ "\$1" == query && "\$3" == x-scheme-handler/taken ]] && echo other.desktop
exit 0
C
printf 'ID=fedora\nPRETTY_NAME="Fedora Linux (test)"\n' >"$W/os-release"; export AAL_OS_RELEASE="$W/os-release"
for x in wine cabextract unzip notify-send lspci xdg-open; do printf '#!/bin/sh\necho "%s $*" >>"%s"\n' "$x" "$W/calls" >"$W/stub/$x"; done
cat >"$W/stub/sudo" <<C
#!/bin/bash
[[ "\$1" == -n && "\$2" == true ]] && exit 1
read -r pw; [[ "\$pw" == "s3cret pass" ]] || { echo "Sorry, try again." >&2; exit 1; }
[[ " \$* " == *" -v "* ]] && exit 0
while [[ "\$1" != /bin/bash ]]; do shift; done; echo "ROOT \${*:4}" >>"$W/calls"; mv "$W/hidden/"* "$W/stub/" 2>/dev/null; exit 0
C
chmod +x "$W/stub/"*
export PATH="$W/stub:$PATH"
answers() { : >"$AAL_ANS"; local a; for a in "$@"; do printf '%s\n' "$a" >>"$AAL_ANS"; done; }
run()     { : >"$W/calls"; : >"$W/calls.pui"; timeout 300 bash "$T" "$@" >"$W/out" 2>&1 </dev/null; }
A=$'\t'

stage "units"
# ================================================================ units
PY() { python3 -IB "$ROOT/winfiles.py" "$@"; }
ok info_nsis  "$(PY info "$SETUP" | grep -E '^(kind|name|installer)=' | paste -sd' ')" "kind=exe name=Demo Notes installer=NSIS"
ok info_plain "$(PY info DemoNotes.exe | grep -cE '^installer=')" 0
ok info_msi   "$(PY info demo-sheets-1.2.0.msi | grep -E '^kind=')" "kind=msi"
ok info_zip   "$(PY info TinyTool-1.0-portable.zip | grep -E '^(kind|name)=' | paste -sd' ')" "kind=zip name=TinyTool"
ok info_other "$(PY info app.c | grep -E '^kind=')" "kind=unknown"
for n in "Fusion Client Downloader.exe" "Fusion Admin Install.exe" "FusionClientInstaller.exe" "Fusion360_Installer.exe"; do cp DemoNotes.exe "$n"; ok "recipe $n" "$(PY info "$n" | grep ^recipe=)" recipe=fusion; done
cp DemoNotes.exe "ColdFusion viewer.exe"; ok no_recipe "$(PY info "ColdFusion viewer.exe" | grep -c ^recipe=)" 0
for n in "CricutDesignSpace-Install-v10.16.5.exe" "Cricut Design Space Setup.exe"; do cp DemoNotes.exe "$n"; ok "recipe $n" "$(PY info "$n" | grep ^recipe=)" recipe=cricut; done
ok split "$(PY split '--p "My Files" "C:\a b\\" \"q\"' | tr '\0' '|')" '--p|My Files|C:\a b\|"q"|'
ok gpu_use "$(cd "$ROOT" && python3 -B - "$W/proc" <<'PYT'
import sys, pathlib
sys.path.insert(0, ".")
import winfiles
root = pathlib.Path(sys.argv[1])
def put(pid, fds, cpu):
    (root / pid / "fdinfo").mkdir(parents=True, exist_ok=True); (root / pid / "fd").mkdir(exist_ok=True)
    for n, t in fds.items(): (root / pid / "fdinfo" / n).write_text(t)
    (root / pid / "stat").write_text("7 (Fusion360.exe) S " + " ".join(["0"] * 10) + " %d 0 0" % cpu)
amd = "pos:\t0\ndrm-driver:\tamdgpu\ndrm-client-id:\t%d\ndrm-pdev:\t0000:03:00.0\ndrm-memory-vram:\t%d KiB\ndrm-engine-gfx:\t%d ns\ndrm-engine-capacity-gfx:\t2\n"
put("7", {"5": amd % (9, 204800, 1000000000), "6": amd % (9, 204800, 1000000000), "8": amd % (10, 1024, 0), "1": "pos:\t0\n"}, 100)
def later(_): put("7", {"5": amd % (9, 409600, 1500000000), "6": amd % (9, 409600, 1500000000), "8": amd % (10, 1024, 250000000)}, 300)
(root / "7/fdinfo/3").symlink_to("gone")            # a file that closes while we look must not stop the check
print(winfiles.gpu_usage([("7", "Fusion360.exe")], 2, root, later))
(root / "8/fdinfo").mkdir(parents=True); (root / "8/fd").mkdir(); (root / "8/fdinfo/4").write_text("pos: 0"); (root / "8/fd/4").symlink_to("/dev/nvidia0")
print(winfiles.gpu_usage([("8", "x.exe")], 2, root, lambda _: None))
PYT
)" "[('Fusion360.exe', 'amdgpu', '0000:03:00.0', '37.5', '401', '100')]
[('x.exe', 'nvidia', '', '0.0', '0', '0')]"
ok icon_png "$(PY icon demo.ico o.png && head -c 24 o.png | tail -c 8 | od -An -tx1 | tr -d ' \n')" "0000003000000030"
ok icon_bmp "$(PY icon small.ico o.png && head -c 24 o.png | tail -c 8 | od -An -tx1 | tr -d ' \n')" "0000001000000010"
( export AAL_SOURCED=1; source "$T"
  [[ "$(slug 'Foo & Bær 2!')" =~ ^foo-b[a-z]*r-2$ ]] || echo slug
  [[ "$(slug '...')" == program ]] || echo slug_empty
  [[ "$(desktop_quote '/a b/$x"100%')" == '"/a b/\\$x\\"100%%"' ]] || echo quote
  app_select '../x' && echo select_escape
  [[ "$(printf 'me.x+1@mail.example.com user%%40mail.com "access_token":"abc.DEF" Authorization: Bearer abcdefgh12 eyJhbGciOi.xx-y_z Token expiring in 14332 seconds' | redact)" == '(e-mail) (e-mail) "access_token":"(removed)" Authorization: Bearer (removed) (removed) Token expiring in 14332 seconds' ]] || echo redact2
  [[ "$(printf 'cricut://?code=abc x adskidmgr:/login?code=S3&y=1 token=zz' | redact)" == 'cricut://?(removed) x adskidmgr:/login?(removed) token=(removed)' ]] || echo redact
  r="$W/partrt"; mkdir -p "$r/lib/wine/x86_64-unix" "$r/lib/wine/x86_64-windows" "$W/parts"
  echo stock1 >"$r/lib/wine/x86_64-unix/winex11.so"; echo stock2 >"$r/lib/wine/x86_64-windows/ntdll.dll"
  echo new1 >"$W/parts/winex11.so"; echo new2 >"$W/parts/ntdll.dll"; WINE_PARTS="$W/parts"; LOG="$W/partlog"
  n="$r/lib/wine/x86_64-windows/ntdll.dll"; install_wine_parts "$r"; install_wine_parts "$r"
  [[ "$(cat "$n" "$n.original" "$r/lib/wine/x86_64-unix/winex11.so")" == $'new2\nstock2\nnew1' ]] || echo parts
  echo newer2 >"$W/parts/ntdll.dll"; install_wine_parts "$r"; [[ "$(cat "$n" "$n.original")" == $'newer2\nstock2' ]] || echo parts_update
  wine_part_back "$n"; install_wine_parts "$r"; [[ "$(cat "$n")" == stock2 && ! -e "$n.original" ]] || echo parts_back
  true ) >"$W/unit.out" 2>&1
ok shell_units "$(cat "$W/unit.out")" ""

stage "first install (packages missing, NSIS)"
# ================================================================ first install (packages missing, NSIS)
mkdir -p "$W/hidden"; mv "$W/stub/cabextract" "$W/hidden/"
REAL_CAB="$(PATH="${PATH#*:}" command -v cabextract)"
answers "--entry.*Install a Windows program${A}0${A}Demo Notes" "--forms${A}0${A}s3cret pass" "is installed.*Open it now${A}1"
xauto() { for _ in $(seq 1 120); do sleep 1; id="$(xdotool search --name 'Demo Notes.*Setup' 2>/dev/null | tail -n1)"; [[ -n "$id" ]] && xdotool key --window "$id" Return 2>/dev/null; [[ -f "$W/stopkeys" ]] && return; done; }
rm -f "$W/stopkeys"; xauto & run install "$SETUP"; touch "$W/stopkeys"
P="$D/apps/demo-notes"; X="$P/prefix/drive_c"
[[ -z "$REAL_CAB" ]] && { yes_ packages_installed 'grep -q "^ROOT .*cabextract" "$W/calls"'; }
no_ password_not_logged 'grep -rq "s3cret" "$D/manager.log"'
yes_ wine_unpacked '[[ -x "$D/wine/12.0-rc2/bin/wine" ]]'
ok status "$(grep ^status= "$P/app.conf")" status=ready
yes_ program_there '[[ -f "$X/Program Files/Demo Notes/DemoNotes.exe" ]]'
ok one_entry "$(cut -f1,2,4 "$P/programs")" "demo-notes${A}Demo Notes${A}--profile \"My Files\" -x"
E="$APPSD/wam-demo-notes.demo-notes.desktop"
yes_ menu_entry 'desktop-file-validate "$E"'
yes_ menu_exec 'grep -qF "launch demo-notes demo-notes" "$E"'
yes_ menu_icon '[[ -s "$P/icons/demo-notes.png" ]] && grep -q "^Icon=$P/icons/demo-notes.png" "$E"'
no_ wine_menu 'find "$XDG_DATA_HOME/applications" "$HOME/Desktop" -name "*.desktop" | grep -vE "wam-|annoying-apps-for-linux" | grep -q .'
no_ real_desktop_clean 'ls "$HOME/Desktop" | grep -q lnk'
yes_ documents_linked '[[ "$(readlink -f "$X/users/$USER/Documents")" == "$HOME/Documents" ]]'
yes_ link_type 'grep -q "^MimeType=x-scheme-handler/demonotes;$" "$APPSD/wam-demo-notes.links.desktop"'
yes_ link_default 'grep -q "^MIME default wam-demo-notes.links.desktop x-scheme-handler/demonotes" "$W/calls"'
yes_ tool_entry 'desktop-file-validate "$APPSD/annoying-apps-for-linux.desktop"'
ok list "$(bash "$T" list)" "Demo Notes${A}demo-notes"

stage "opening it"
# ================================================================ opening it
answers; ( run launch demo-notes demo-notes ) & LP=$!
for _ in $(seq 1 40); do sleep 0.5; [[ -f "$X/demo-args.txt" ]] && xdotool search --name '^Demo Notes$' >/dev/null 2>&1 && break; done
ok started_with "$(tr -d '\r' <"$X/demo-args.txt")" '[--profile "My Files" -x] in C:\Program Files\Demo Notes'
yes_ window_shows 'xdotool search --name "^Demo Notes$" >/dev/null 2>&1'
ok procs "$(PY procs "$P/prefix" | cut -f2)" "DemoNotes.exe"
: >"$X/demo-args.txt"; timeout 60 bash "$T" open-url demo-notes 'demonotes://signin?code=TOP&x=a b' >/dev/null 2>&1
ok link_opened "$(tr -d '\r' <"$X/demo-args.txt" | sed 's/ in .*//')" '[--url "demonotes://signin?code=TOP&x=a b"]'
no_ link_not_logged 'grep -rq "code=TOP" "$D"/*.log "$P"/*.log'
answers "--list.*Demo Notes${A}0${A}Force it to stop (if it hangs)" ; ( : >"$W/calls"; timeout 20 bash "$T" settings demo-notes >/dev/null 2>&1 & sleep 6; answers; wait )
ok stopped "$(PY procs "$P/prefix" all | wc -l)" 0
wait "$LP"

# a program that fails at once says so
sed -i 's/--profile "My Files" -x/--fail/' "$P/programs"; answers "closed right after starting${A}0${A}Close"
run launch demo-notes; yes_ failure_told 'grep -q "closed right after starting" "$W/calls"'

# a program that moved (an update) is found again
mv "$X/Program Files/Demo Notes/DemoNotes.exe" "$X/Program Files/Demo Notes/DemoNotes2.exe"
answers; run launch demo-notes; yes_ missing_told "grep -q \"isn't there any more\" \"\$W/calls\""
mv "$X/Program Files/Demo Notes/DemoNotes2.exe" "$X/Program Files/Demo Notes/DemoNotes.exe"

stage "graphics"
# ================================================================ graphics
answers "Graphics for.*Use Direct3D through${A}0${A}Use Direct3D through Vulkan (DXVK): usually faster for 3D programs" "Graphics for${A}1" "--list.*Force it${A}0${A}Graphics..."
( : >"$W/calls"; timeout 40 bash "$T" settings demo-notes >/dev/null 2>&1 & for _ in $(seq 1 60); do sleep 0.5; grep -q '^dxvk=on' "$P/app.conf" && break; done; answers "--list${A}1"; wait )
ok dxvk_64 "$(cat "$X/windows/system32/d3d11.dll" 2>/dev/null)" "dxvk64 d3d11"
ok dxvk_32 "$(cat "$X/windows/syswow64/dxgi.dll" 2>/dev/null)" "dxvk32 dxgi"
( export WINEPREFIX="$P/prefix"; timeout 40 "$WT/bin/wineserver" -w )
yes_ dxvk_reg 'grep -q "^\"\*d3d11\"=\"native,builtin\"" "$P/prefix/user.reg"'
answers "Graphics for.*DXVK.*Use Wine${A}0${A}Use Wine's own Direct3D" "Graphics for${A}1" "--list.*Force it${A}0${A}Graphics..."
( timeout 40 bash "$T" settings demo-notes >/dev/null 2>&1 & for _ in $(seq 1 60); do sleep 0.5; grep -q '^dxvk=off' "$P/app.conf" && break; done; answers "--list${A}1"; wait )
yes_ dxvk_removed 'cmp -s "$D/wine/12.0-rc2/lib/wine/x86_64-windows/d3d11.dll" "$X/windows/system32/d3d11.dll"'
( export WINEPREFIX="$P/prefix"; timeout 40 "$WT/bin/wineserver" -w )
no_ dxvk_unreg 'grep -q "d3d11" "$P/prefix/user.reg"'

stage "MSI, portable, zip, cancelled, wrong files"
# ================================================================ MSI, portable, zip, cancelled, wrong files
answers "--entry${A}0${A}Demo Sheets & Co" "is installed.*Open it now${A}1"
cp demo-sheets-1.2.0.msi "$W/files/quiet.msi"; run install "$W/files/quiet.msi"
S="$D/apps/demo-sheets-co"
ok msi_entry "$(cut -f2 "$S/programs" 2>/dev/null)" "Demo Sheets"
yes_ msi_entry_valid 'desktop-file-validate "$APPSD/wam-demo-sheets-co.demo-sheets.desktop"'
yes_ msi_icon '[[ -s "$S/icons/demo-sheets.png" ]]'
yes_ separate '[[ ! -e "$S/prefix/drive_c/Program Files/Demo Notes" ]]'
cp DemoNotes.exe "$HOME/Downloads/NoteThing.exe"
answers "The program itself${A}0" "--list.*already installed${A}0${A}Install a separate copy" "--entry${A}0${A}Note Thing" "is installed.*Open it now${A}1"
run install "$HOME/Downloads/NoteThing.exe"
yes_ portable '[[ -f "$D/apps/note-thing/prefix/drive_c/Program Files/Note Thing/NoteThing.exe" ]] && [[ -s "$D/apps/note-thing/programs" ]]'
yes_ portable_only_itself '[[ ! -e "$D/apps/note-thing/prefix/drive_c/Program Files/Note Thing/Demo-Notes-Setup-2.5.0-x64.exe" ]]'
answers "--entry${A}0${A}TinyTool" "is installed.*Open it now${A}1"; run install "$W/files/TinyTool-1.0-portable.zip"
yes_ zip 'grep -q "Tiny Tool/TinyTool.exe" "$D/apps/tinytool/programs"'
answers "--entry${A}0${A}Broken" "doesn't seem to be installed${A}0${A}Remove what's there"
cp fake.exe "$W/files/broken-setup.exe"; run install "$W/files/broken-setup.exe"
yes_ failed_removed '[[ ! -e "$D/apps/broken" ]]'
run install "$W/files/app.c"; yes_ wrong_file "grep -q \"isn't a Windows program\" \"\$W/calls\""
answers "--entry${A}1"; n="$(ls "$D/apps" | wc -l)"; run install "$SETUP"; answers "--list.*already installed${A}1"; run install "$SETUP"; ok cancel_leaves_nothing "$(ls "$D/apps" | wc -l)" "$n"

stage "Fusion"
# ================================================================ Fusion
answers "one-time|Autodesk Fusion is installed${A}1"; : >"$W/calls"
run fusion; F="$D/apps/autodesk-fusion"; FX="$F/prefix/drive_c"
ok fusion_status "$(grep ^status= "$F/app.conf")" status=ready
ok fusion_steps "$(grep ^steps_done= "$F/app.conf" | tr -s ' ')" "steps_done= prefix parts webview fusion "
ok fusion_tricks "$(grep '^TRICKS' "$W/calls" | sed 's/TRICKS -q //' | paste -sd' ')" "corefonts vcrun2022 msxml6 msxml4 atmlib gdiplus winhttp dotnet452 fontsmooth=rgb win10"
yes_ fusion_dxvk 'grep -q ^dxvk=on "$F/app.conf"'
yes_ fusion_panels 'grep -q "\"ManagedPopupClass\"=\"QWindowToolSaveBits\"" "$F/prefix/user.reg"'
yes_ fusion_entry 'desktop-file-validate "$APPSD/wam-autodesk-fusion.autodesk-fusion.desktop" && grep -q "^StartupWMClass=fusion360.exe" "$APPSD/wam-autodesk-fusion.autodesk-fusion.desktop"'
yes_ fusion_links 'grep -q "x-scheme-handler/adskidmgr;" "$APPSD/wam-autodesk-fusion.links.desktop"'
mkdir -p "$FX/Program Files/Autodesk/webdeploy/production/def456"; cp DemoNotes.exe "$FX/Program Files/Autodesk/webdeploy/production/def456/Fusion360.exe"   # Fusion updated itself
answers; ( run launch autodesk-fusion ) & LP=$!; for _ in $(seq 1 60); do sleep 0.5; [[ -f "$FX/demo-args.txt" ]] && break; done; sleep 1
yes_ fusion_newest 'grep -q "def456" "$FX/demo-args.txt" && grep -q def456 "$F/programs"'
FP="$(PY procs "$F/prefix" | cut -f1 | head -n1)"
yes_ fusion_env 'tr "\0" "\n" <"/proc/$FP/environ" | grep -q "^QTWEBENGINE_CHROMIUM_FLAGS=--no-sandbox$" && tr "\0" "\n" <"/proc/$FP/environ" | grep -q "d3dcompiler_47,d3dcompiler_43=n,b"'
O="$FX/users/$USER/AppData/Roaming/Autodesk/Neutron Platform/Options/NMachineSpecificOptions.xml"
answers "Is the graphics card used${A}0" "Graphics for${A}0${A}Check that the graphics card is used" "--list.*Force it${A}0${A}Graphics..."
( AAL_GPU_SECONDS=1 timeout 60 bash "$T" settings autodesk-fusion >/dev/null 2>&1 & for _ in $(seq 1 60); do sleep 0.5; grep -qE "measure it|uses the graphics|is doing the work|OpenGL runs on" "$W/calls" && break; done; answers "--list${A}1"; wait )
yes_ fusion_gpu_check 'grep -qE "measure it|OpenGL runs on the processor" "$W/calls"'
yes_ fusion_view 'iconv -f utf-16 -t utf-8 "$O" | grep -q "driverOptionId.*VirtualDeviceGLCore"'
: >"$FX/demo-args.txt"; timeout 60 bash "$T" open-url autodesk-fusion 'adskidmgr:/login?code=S3C&state=9' >/dev/null 2>&1
ok fusion_signin "$(tr -d '\r' <"$FX/demo-args.txt" | sed 's/ in .*//')" "[adskidmgr:/login?code=S3C&state=9]"
answers "--list.*Force it${A}0${A}Force it to stop (if it hangs)"; ( timeout 15 bash "$T" settings autodesk-fusion >/dev/null 2>&1 & sleep 5; answers "--list${A}1"; wait ); wait "$LP"
yes_ fusion_hides_wine 'grep -q "\"HideWineExports\"=\"Y\"" "$F/prefix/user.reg"'
b1="$(grep -A9 'PrefetchParameters' "$F/prefix/system.reg" | grep BootId)"; yes_ fusion_bootid '[[ -n "$b1" && "$b1" != *"dword:00000001"* ]]'
# interrupted setup continues where it stopped
sed -i 's/^status=.*/status=installing/; s/^steps_done=.*/steps_done= prefix parts /' "$F/app.conf"; answers "Autodesk Fusion is installed${A}1"; run fusion
ok fusion_resume "$(grep -c '^TRICKS' "$W/calls"):$(grep ^status= "$F/app.conf")" "0:status=ready"
AD="$FX/users/$USER/AppData/Local/Autodesk"; mkdir -p "$AD/Identity Services/Log" "$AD/Autodesk Fusion 360/logs"
echo "x" >"$AD/Identity Services/idservices.db"
{ echo "start"; echo "ERROR entitlement check failed: HTTP 403 for a.b@example.com access_token=S3Cxyz"; for i in $(seq 20); do echo "line $i"; done; } | iconv -t utf-16 >"$AD/Autodesk Fusion 360/logs/AppLogFile.log"
run report autodesk-fusion; cp "$HOME/Desktop/annoying-apps-help-report.txt" "$W/r1"
yes_ report_fusion_logs 'grep -q "ERROR entitlement check failed: HTTP 403 for (e-mail) access_token=(removed)" "$W/r1"'
rm -f "$FX/demo-args.txt"
answers "Problems signing in to Fusion${A}0${A}2. Forget the saved sign-in and start over" "--list.*Force it${A}0${A}Sign-in problems..."
( : >"$W/calls"; timeout 60 bash "$T" settings autodesk-fusion >/dev/null 2>&1 ) & LP=$!
for _ in $(seq 1 60); do sleep 0.5; [[ -f "$FX/demo-args.txt" ]] && break; done
yes_ signin_reset '[[ -f "$FX/demo-args.txt" ]] && [[ -f "$(echo "$AD/Identity Services.old-"*)/idservices.db" ]] && [[ ! -f "$AD/Identity Services/idservices.db" ]]'
answers "--list.*Force it${A}0${A}Force it to stop (if it hangs)"; ( timeout 15 bash "$T" settings autodesk-fusion >/dev/null 2>&1 & sleep 5; answers "--list${A}1"; wait ); wait "$LP"
ok fusion_once "$(ls -d "$D/apps/"autodesk-fusion* | wc -l)" 1
answers "This is Autodesk Fusion${A}1"; run install "$W/files/Fusion Client Downloader.exe"; yes_ fusion_recognised 'grep -q "This is Autodesk Fusion" "$W/calls"'

stage "moving in from the older tools"
# ================================================================ moving in
O="$XDG_DATA_HOME/windows-app-manager"; OC="$XDG_DATA_HOME/cricut-linux-manager"; C="$D/cricut"
CX="drive_c/users/$USER/AppData/Local/Programs/Cricut Design Space/Cricut Design Space.exe"
for _ in $(seq 1 20); do pgrep -f "$D/apps" >/dev/null || break; sleep 0.5; done
old_layout() {   # as the two older tools left it
    mv "$D" "$O"; sed -i "s|$D/|$O/|g" "$O"/apps/*/programs; cp "$APPSD/annoying-apps-for-linux.desktop" "$APPSD/windows-app-manager.desktop"; rm -f "$APPSD/annoying-apps-for-linux.desktop"
    sed -i "s|^Exec=.*annoying-apps.sh\"|Exec=\"$O/Windows-App-Manager.AppImage\"|; s|$D/|$O/|g" "$APPSD"/wam-*.desktop; echo old >"$O/Windows-App-Manager.AppImage"
    mkdir -p "$OC/prefix/$(dirname "$CX")" "$OC/wine/11.21-staging/bin"; echo x >"$OC/prefix/$CX"; echo old | tee "$OC/Cricut-Linux-Manager.AppImage" >"$OC/manager.log"
    printf 'graphics_mode=vulkan\nprefix_wine_bin=%s/wine/11.21-staging/bin/wine\ntool_version=1.4.0\n' "$OC" >"$OC/state"; echo png >"$OC/icon.png"
    for n in cricut-design-space cricut-linux-manager; do printf '[Desktop Entry]\nType=Application\nName=%s\nExec="%s/Cricut-Linux-Manager.AppImage" launch %%u\n' "$n" "$OC" >"$APPSD/$n.desktop"; done
    cp "$APPSD/cricut-design-space.desktop" "$HOME/Desktop/Cricut Design Space.desktop"
}
old_layout
exec 7>"$O/.lock"; flock -n 7                                             # the old tool is busy: nothing may move
answers "have to be closed first${A}1"; run list; yes_ move_waits '[[ -d "$O/apps/demo-notes" && -d "$OC/prefix" && ! -e "$D/apps/demo-notes" ]] && grep -q "Windows App Manager" "$W/calls"'
exec 7>&-
answers; run list
yes_ moved '[[ -d "$P" && -d "$S" && -f "$F/app.conf" && -f "$C/prefix/$CX" ]] && [[ ! -e "$O" && ! -e "$OC" && ! -e "$D/.moving" ]]'
yes_ moved_told 'grep -q "Your programs have moved in" "$W/calls"'
no_ moved_old_paths 'grep -rlE "windows-app-manager|cricut-linux-manager|Manager.AppImage" "$APPSD" "$HOME/Desktop" "$D"/apps/*/programs "$D"/apps/*/app.conf "$C/state" | grep -q .'
yes_ moved_old_entries '[[ ! -e "$APPSD/windows-app-manager.desktop" && ! -e "$APPSD/cricut-linux-manager.desktop" && -f "$APPSD/annoying-apps-for-linux.desktop" ]]'
yes_ moved_links 'grep -q "annoying-apps.sh\" open-url autodesk-fusion" "$APPSD/wam-autodesk-fusion.links.desktop"'
yes_ moved_cricut 'grep -q "annoying-apps.sh\" cricut launch %u" "$APPSD/cricut-design-space.desktop" && grep -q "annoying-apps.sh\" cricut launch" "$HOME/Desktop/Cricut Design Space.desktop"'
ok moved_cricut_state "$(paste -sd' ' "$C/state")" "graphics_mode=vulkan prefix_wine_bin=$C/wine/11.21-staging/bin/wine tool_version=1.4.0"
no_ moved_cricut_leftovers 'ls "$C"/*.AppImage "$C/manager.log" 2>/dev/null | grep -q .'
rm -f "$P/prefix/drive_c/demo-args.txt"                                  # a moved program still starts
bash "$T" launch demo-notes >/dev/null 2>&1 & LP=$!
for _ in $(seq 1 60); do sleep 0.5; [[ -f "$P/prefix/drive_c/demo-args.txt" ]] && break; done
yes_ moved_starts '[[ -f "$P/prefix/drive_c/demo-args.txt" ]]'
answers "--list.*Force it${A}0${A}Force it to stop (if it hangs)"; ( timeout 15 bash "$T" settings demo-notes >/dev/null 2>&1 & sleep 5; answers "--list${A}1"; wait ); wait "$LP"
answers "^.*--list${A}1"; run menu; yes_ moved_once '! grep -q "moved in" "$W/calls" && grep -q "▸ Cricut Design Space" "$W/calls" && ! grep -q "Install Cricut" "$W/calls" && ! grep -q "Install Autodesk" "$W/calls"'
answers "already installed${A}1"; run install "$W/files/CricutDesignSpace-Install-v10.16.5.exe"; yes_ cricut_recognised 'grep -q "Cricut Design Space is already installed" "$W/calls"'
ok list_all "$(bash "$T" list | cut -f1 | sort | paste -sd,)" "$( { echo "Cricut Design Space"; for f in "$D"/apps/*/app.conf; do sed -n 's/^name=//p' "$f"; done; } | sort | paste -sd,)"
# closing Cricut's own page leads back to the main menu
answers "Choose a program${A}0${A}▸ Cricut Design Space" "--list.*Check for updates${A}1"
( : >"$W/calls"; timeout 60 bash "$T" menu >/dev/null 2>&1 & sleep 5; answers "--list${A}1"; wait )
yes_ menu_returns '(( $(grep -c "Sign-in not working" "$W/calls") >= 2 ))'

stage "report, uninstall"
# ================================================================ report, uninstall
answers; run report; R="$HOME/Desktop/annoying-apps-help-report.txt"
yes_ report 'grep -q "======== Autodesk Fusion" "$R" && grep -q "======== Demo Notes" "$R" && grep -q "======== Cricut Design Space" "$R" && grep -q "^Graphics mode:   vulkan" "$R"'
no_ report_clean 'grep -qE "S3C|TOP|s3cret" "$R"'
echo keep >"$HOME/Documents/mine.txt"
answers "Uninstall Demo Notes${A}1"; run uninstall demo-notes; yes_ uninstall_asks '[[ -d "$P" ]]'
answers; run uninstall demo-notes
yes_ uninstalled '[[ ! -e "$P" ]] && ! ls "$APPSD"/wam-demo-notes.* >/dev/null 2>&1'
yes_ others_stay '[[ -d "$S" && -f "$APPSD/wam-demo-sheets-co.demo-sheets.desktop" && -f "$HOME/Documents/mine.txt" ]]'
answers "^.*--list.*Choose a program${A}0${A}More..." "--list.*Annoying Apps for Linux 2${A}0${A}Remove Annoying Apps for Linux"
run menu; yes_ tool_removed '[[ ! -e "$D" ]] && ! ls "$APPSD"/*.desktop "$HOME"/Desktop/*.desktop >/dev/null 2>&1 && [[ -f "$HOME/Documents/mine.txt" ]]'
echo "TOTAL: PASS=$PASS FAIL=$FAIL"; (( FAIL == 0 ))
