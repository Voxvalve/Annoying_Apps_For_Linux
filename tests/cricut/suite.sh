#!/usr/bin/env bash
# Test suite for Cricut Design Space (lib/cricut.sh) — run as a normal user:  bash tests/cricut/suite.sh
# Everything external (wine, zenity, curl, sudo, KWin, ...) is replaced by stubs
# in /tmp/suite; nothing on the real system is touched. Needs node for the KWin checks.
set -u
T="$(cd "$(dirname "$0")/../.." && pwd)/annoying-apps.sh"
W=/tmp/suite; rm -rf "$W"; mkdir -p "$W/stub" "$W/home/Desktop"
pkill -u "$(id -u)" -f 'Cricut Design Space\.exe' 2>/dev/null; sleep 0.2   # leftovers of an earlier run
export HOME="$W/home" XDG_DATA_HOME="$W/home/.local/share" USER="${USER:-tester}"
export PATH="$W/stub:$PATH"
unset XDG_CURRENT_DESKTOP KDE_FULL_SESSION
TOOL="$XDG_DATA_HOME/annoying-apps-for-linux"   # the tool's folder
D="$TOOL/cricut"                                # Cricut's part of it
CALLS="$W/calls"; ANS="$W/answers"
PASS=0; FAIL=0
ok()  { if [[ "$2" == "$3" ]]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL $1: got [$2] want [$3]"; fi; }
yes_() { if eval "$2"; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL $1: $2"; fi; }
no_()  { if eval "$2"; then FAIL=$((FAIL+1)); echo "FAIL $1: (should be false) $2"; else PASS=$((PASS+1)); fi; }
has() { if [[ "$2" == *"$3"* ]]; then PASS=$((PASS+1)); else FAIL=$((FAIL+1)); echo "FAIL $1: missing [$3]"; fi; }   # has NAME TEXT PART
answers() { printf '%s\n' "$@" >"$ANS"; }

# ---------------------------------------------------------------- stubs
cat >"$W/stub/zenity" <<'EOF'
#!/bin/bash
W=/tmp/suite
for a; do case "$a" in
  --progress) t=""; for b; do case "$b" in --title=*) t="${b#--title=}";; esac; done
              echo "PROGRESS $t" >>"$W/calls"; cat >"$W/last-progress-feed"; exit 0;;
  --version)  echo 4.0.1; exit 0;;
esac; done
kind=""; for a; do case "$a" in --question|--info|--error|--list|--entry|--forms|--file-selection|--text-info) kind="${a#--}";; esac; done
txt=""; for a; do case "$a" in --text=*) txt="${a#--text=}";; esac; done
echo "DIALOG $kind ${txt:0:90}" >>"$W/calls"
ans="0"
if [ -s "$W/answers" ]; then ans="$(head -n1 "$W/answers")"; sed -i '1d' "$W/answers"; fi
rc="${ans%%:*}"; case "$ans" in *:*) printf '%s\n' "${ans#*:}";; esac
exit "$rc"
EOF
cat >"$W/stub/wine" <<'EOF'
#!/bin/bash
W=/tmp/suite
via=system; case "$0" in */annoying-apps-for-linux/cricut/wine/*) via=ours;; esac
case "$1" in
 --version) if [ $via = ours ]; then echo "wine-11.21 (Staging)"; else echo wine-11.0; fi; exit 0;;
 wineboot)  echo "WINE wineboot $2 overrides=[${WINEDLLOVERRIDES:-}] via=$via" >>"$W/calls"
            mkdir -p "$WINEPREFIX/drive_c/windows/system32" "$WINEPREFIX/drive_c/windows/syswow64" "$WINEPREFIX/dosdevices"
            touch "$WINEPREFIX/system.reg"; exit 0;;
 winecfg)   echo "WINE winecfg $*" >>"$W/calls"; exit 0;;
 reg)       case "$2" in import) echo "WINE reg import via=$via" >>"$W/calls"; cat "$3" >>"$W/reg-imports";; esac; exit 0;;
esac
if [ "${2:-}" = /S ]; then
  mb=on; case "${WINEDLLOVERRIDES:-}" in *winemenubuilder.exe=d*) mb=off;; esac
  echo "WINE install $(basename "$1") menubuilder=$mb" >>"$W/calls"
  ver=$(sed 's/.*-v//' "$1")
  d="$WINEPREFIX/drive_c/users/tester/AppData/Local/Programs/Cricut Design Space"; mkdir -p "$d"; touch "$d/Cricut Design Space.exe"
  P="$d/resources/plugins"; mkdir -p "$P/device-common" "$P/cricut-device-io"   # the machine helpers: 32- and 64-bit
  cp "$W/pe-x86.bin" "$P/device-common/CricutDevice.exe"; cp "$W/pe-x64.bin" "$P/cricut-device-io/CricutDeviceIO.exe"
  printf '[Software\\\\Microsoft\\\\Windows\\\\CurrentVersion\\\\Uninstall\\\\abc] 1\n"DisplayName"="Cricut Design Space %s"\n"DisplayVersion"="%s"\n' "$ver" "$ver" >"$WINEPREFIX/user.reg"
  if [ $mb = on ]; then   # what Wine's menu builder would leave behind
    A="$XDG_DATA_HOME/applications"; mkdir -p "$A/wine/Programs" "$XDG_DATA_HOME/icons/hicolor/256x256/apps"
    printf 'PNGDATA' >"$XDG_DATA_HOME/icons/hicolor/256x256/apps/1A2B_Cricut Design Space.0.png"
    for f in "$A/wine/Programs/Cricut Design Space.desktop" "$A/wine-protocol-cricut.desktop" "$HOME/Desktop/Cricut Design Space.desktop"; do
      printf '[Desktop Entry]\nName=Cricut Design Space\nExec=env WINEPREFIX="%s" wine C:\\\\x.exe\n' "$WINEPREFIX" >"$f"
    done
  fi
  exit 0
fi
echo "APP args=[$(printf '%s ' "${@:2}")] dxvkfilter=[${DXVK_FILTER_DEVICE_NAME:-}] overrides=[${WINEDLLOVERRIDES:-}] via=$via" >>"$W/calls"
# pretend Chromium's GPU process fails in "drawing only" mode
case " $* " in *" --disable-gpu-compositing "*) echo "[1:ERROR:gpu_process_host.cc] GPU process exited unexpectedly: exit_code=34";; esac
exit 0
EOF
cat >"$W/stub/curl" <<'EOF'
#!/bin/bash
W=/tmp/suite; out=""; url=""; head=0; w=""
while [ $# -gt 0 ]; do case "$1" in -o) out=$2; shift;; -w) w=$2; shift;; -*I*) head=1;; http*) url=$1;; esac; shift; done
echo "CURL $url" >>"$W/calls"
case "$url" in
 *latest.json) cat "$W/feed.json";;
 */releases/latest) [ -n "$w" ] && echo "https://github.com/x/y/releases/tag/v0.0.1";;
 *.exe) if [ $head = 1 ]; then echo "content-length: $(stat -c%s "$W/installer.bin")"; else cp "$W/installer.bin" "$out"; fi;;
 *wine-test.tar.xz) [ -f "$W/no-wine-download" ] && exit 22
                    if [ $head = 1 ]; then echo "content-length: $(stat -c%s "$W/wine-test.tar.xz")"; else cp "$W/wine-test.tar.xz" "$out"; fi;;
esac
EOF
for t in wineserver xdg-mime update-desktop-database gio xdg-open notify-send lsusb udevadm; do
  printf '#!/bin/sh\necho "%s $*" >>/tmp/suite/calls\n[ "$1" = query ] && echo cricut-design-space.desktop\nexit 0\n' "$t" >"$W/stub/$t"
done
printf '#!/bin/sh\ncat /tmp/suite/lspci.txt 2>/dev/null\n' >"$W/stub/lspci"
printf '#!/bin/sh\necho "STTY $*" >>/tmp/suite/calls\n' >"$W/stub/stty"
chmod +x "$W/stub/"*

# ---------------------------------------------------------------- fixtures
mkpe() {   # mkpe FILE MACHINE_BYTES [TEXT]  -> a tiny file with a PE header for that machine
  mkdir -p "$(dirname "$1")"
  { printf 'MZ'; head -c 58 /dev/zero; printf '\x40\x00\x00\x00PE\x00\x00'; printf "$2"; printf '%s' "${3:-}"; } >"$1"
}
mkpe "$W/pe-x86.bin" '\x4c\x01' exe32; mkpe "$W/pe-x64.bin" '\x64\x86' exe64
for n in propsys windows.devices.enumeration gdiplus; do   # the fixed Wine parts
  mkpe "$W/dlls/x86/$n.dll" '\x4c\x01' "$n-32"; mkpe "$W/dlls/x64/$n.dll" '\x64\x86' "$n-64"
done
echo "readme" >"$W/dlls/README.txt"
mkdir -p "$W/rt/wine-11.21-staging-amd64-wow64/bin"            # our Wine, as a download
cp "$W/stub/wine" "$W/stub/wineserver" "$W/rt/wine-11.21-staging-amd64-wow64/bin/"
tar -cJf "$W/wine-test.tar.xz" -C "$W/rt" wine-11.21-staging-amd64-wow64
mkcricut() {   # mkcricut DIR -> a Cricut Maker 4 on ttyACM0 (fake /sys and /dev)
  local u="$1/sys/devices/pci0000:00/usb3/3-2"
  mkdir -p "$u/3-2:1.0/tty/ttyACM0" "$1/sys/class/tty" "$1/devroot/dev/serial/by-id"
  printf '20d3\n' >"$u/idVendor"; printf '0036\n' >"$u/idProduct"; printf '0100\n' >"$u/bcdDevice"
  printf 'X000000A0000\n' >"$u/serial"; printf 'Cricut Inc\n' >"$u/manufacturer"; printf 'Cricut Maker 4\n' >"$u/product"
  ln -s ../../../3-2:1.0 "$u/3-2:1.0/tty/ttyACM0/device"
  ln -s ../../devices/pci0000:00/usb3/3-2/3-2:1.0/tty/ttyACM0 "$1/sys/class/tty/ttyACM0"
  : >"$1/devroot/dev/ttyACM0"
  ln -s ../../ttyACM0 "$1/devroot/dev/serial/by-id/usb-Cricut_Inc_Cricut_Maker_4_X000000A0000-if00"
}
export AAL_WINE_URL="https://example.invalid/wine-test.tar.xz"
AAL_WINE_SHA256="$(sha256sum "$W/wine-test.tar.xz" | cut -d' ' -f1)"; export AAL_WINE_SHA256
export AAL_HELPER_DLLS="$W/dlls" AAL_UDEV_RULE="$W/udev/70-cricut-linux-manager.rules"
export AAL_SYSFS="$W/nousb/sys" AAL_DEVROOT="$W/nousb/devroot"   # no Cricut plugged in (section D plugs one in)
export AAL_USB_WATCH_DELAY=0   # the USB watcher stops right away when the (stub) app isn't running
mkdir -p "$W/udev" "$AAL_SYSFS/class/tty" "$AAL_DEVROOT/dev"
( AAL_SOURCED=1; AAL_MODULE=cricut; source "$T"; udev_rule_text ) >"$AAL_UDEV_RULE"   # the current rule is installed
PFX="$D/prefix"
RT="$D/wine/11.21-staging"
publish() {   # publish VERSION  -> fake Cricut feed + installer
  echo "FAKE-INSTALLER-v$1" >"$W/installer.bin"
  local h; h=$(sha512sum "$W/installer.bin" | cut -d' ' -f1)
  printf '{"latestVersion":"%s","latestInstallFile":"CricutDesignSpace-Install-v%s.exe","latestUpdateFile":"CricutDesignSpace-Install-v%s.exe","latestUpdateFileHash":"%s","paused":false}' "$1" "$1" "$1" "$h" >"$W/feed.json"
}
run() { : >"$CALLS"; timeout 60 bash "$T" cricut "$@" >/dev/null 2>&1; }

# ================================================================ A. units
(
  PASS=0; FAIL=0
  export AAL_SOURCED=1 AAL_MODULE=cricut
  # shellcheck disable=SC1090
  source "$T"
  H=$(printf 'AB%.0s' {1..64})
  parse_feed <<<"{\"latestVersion\":\"10.15.111\",\"latestInstallFile\":\"CricutDesignSpace-Install-v10.15.111.exe\",\"latestUpdateFile\":\"CricutDesignSpace-Install-v10.15.111.exe\",\"latestUpdateFileHash\":\"$H\",\"paused\":false}"
  ok feed_version "$LATEST_VERSION" 10.15.111
  ok feed_hash_lower "${LATEST_HASH:0:4}" abab
  no_ feed_rejects_paths 'parse_feed <<<"{\"latestVersion\":\"1.0\",\"latestInstallFile\":\"../evil.exe\"}"'
  yes_ vgt1 'version_gt 10.15.111 10.9.200'; no_ vgt2 'version_gt 10.9.200 10.15.111'; no_ vgt3 'version_gt 1.0 1.0'

  # graphics modes
  mkdir -p "$D"; : >"$STATE"
  ok mode_default "$(graphics_mode)" safe
  state_set safe_graphics off;  ok mode_migrated_off "$(graphics_mode)" default
  state_set graphics_mode bogus; ok mode_invalid "$(graphics_mode)" safe
  state_set graphics_mode vulkan; ok mode_vulkan "$(graphics_mode)" vulkan
  ok flags_safe "$(graphics_flags safe | tr '\n' ' ')" "--disable-gpu --enable-unsafe-swiftshader "
  ok flags_vulkan "$(graphics_flags vulkan | tr '\n' ' ')" "--use-angle=vulkan --disable-gpu-sandbox "
  ok flags_default "$(graphics_flags default | tr '\n' ' ')" ""
  printf '00:02.0 VGA compatible controller: Intel Corporation Raptor Lake-P [Iris Xe Graphics]\n01:00.0 3D controller: NVIDIA Corporation AD107GLM [RTX 2000 Ada]\n' >"$W/lspci.txt"
  ok igpu_intel "$(igpu_vendor)" Intel
  yes_ modes_has_igpu 'grep -qx d3d-igpu <<<"$(available_modes)"'
  printf '05:00.0 VGA compatible controller: Advanced Micro Devices, Inc. [AMD/ATI] Rembrandt\n01:00.0 VGA compatible controller: NVIDIA Corporation GA107M\n' >"$W/lspci.txt"
  ok igpu_amd "$(igpu_vendor)" AMD
  printf '00:02.0 VGA compatible controller: Intel Corporation UHD 620\n' >"$W/lspci.txt"
  ok igpu_none "$(igpu_vendor)" ""
  no_ modes_no_igpu 'grep -qx d3d-igpu <<<"$(available_modes)"'
  printf '[1:1:ERROR:gpu_process_host.cc(990)] GPU process exited unexpectedly: exit_code=34\n' >"$APP_LOG"
  yes_ gpu_failure_seen 'app_log_shows_gpu_failure'
  printf 'info:  DXVK: 2.7.1\n[1:ERROR:network_change_notifier_win.cc] WSALookupServiceBegin failed with: 8\n' >"$APP_LOG"
  no_ gpu_failure_not_seen 'app_log_shows_gpu_failure'

  # log cleaning
  printf '[2026-01-01 10:00:00] RUN: x\nMESA-EGL: warning: pci id for fd 42\n0024:fixme:ntdll:stub\n[ 12/136] Installing wine-core <&> 100%%\n' >"$LOG"
  ok last_line "$(last_log_line)" "[ 12/136] Installing wine-core  100%"
  log "RUN: create_prefix"
  ok last_line_skips_internal "$(last_log_line)" "[ 12/136] Installing wine-core  100%"
  ok tail_clean "$(log_tail_clean 5 | wc -l | tr -d ' ')" 3

  # progress window text
  PUI_DIR="$W/pui"; mkdir -p "$PUI_DIR"; : >"$PUI_DIR/open"
  pui_put steps "$(printf '%s\n' "One" "Two" "Three")"; pui_put headline "Head"; pui_step 1 "12 MB of 300 MB"
  txt="$(pui_text "$PUI_DIR")"
  yes_ pui_done_mark '[[ "$txt" == *"✓    One"* ]]'
  yes_ pui_current_mark '[[ "$txt" == *"➜    Two"* ]]'
  yes_ pui_pending_mark '[[ "$txt" == *"·     Three"* ]]'
  yes_ pui_status '[[ "$txt" == *"0:0"?"  ·  12 MB of 300 MB"* ]]'
  yes_ pui_latest '[[ "$txt" == *"Latest: [ 12/136] Installing"* ]]'
  no_ pui_one_line '[[ "$txt" == *$'"'"'\n'"'"'* ]]'
  pui_done "All done!" $'line one\nline two'
  txt="$(pui_text "$PUI_DIR")"
  yes_ pui_done_all_ticked '[[ "$txt" == *"✓    Three"* ]]'
  yes_ pui_done_status '[[ "$txt" == *"line one\\nline two"* ]]'
  : >"$PUI_DIR/details"; txt="$(pui_text "$PUI_DIR")"
  yes_ pui_details '[[ "$txt" == *"Details (latest lines of the log):"* ]]'
  PUI_DIR=""

  # KWin scripts are valid JavaScript
  kwin_raise_js 1234 "" true >"$W/a.js"; kwin_raise_js 0 "cricut design space" false >"$W/b.js"
  yes_ js_pid_syntax 'node --check "$W/a.js" 2>/dev/null'
  yes_ js_class_syntax 'node --check "$W/b.js" 2>/dev/null'
  # ...and they do the right thing against a fake KWin
  cat >"$W/kwin-sim.js" <<'JS'
const fs = require("fs");
function run(file, flavour, wins, later) {
  let activated = null, handler = null;
  const sig = { connect: f => handler = f };
  const ws = {};
  if (flavour === "p6-list")  { ws.windowList = () => wins; ws.windowAdded = sig; }
  if (flavour === "p6-stack") { ws.stackingOrder = wins;    ws.windowAdded = sig; }
  if (flavour === "p5")       { ws.clientList = () => wins; ws.clientAdded = sig; }
  Object.defineProperty(ws, flavour === "p5" ? "activeClient" : "activeWindow", { set(w) { activated = w; } });
  new Function("workspace", fs.readFileSync(file, "utf8"))(ws);
  if (later && handler) handler(later);
  return activated;
}
const out = [];
for (const fl of ["p6-list", "p6-stack", "p5"]) {
  const a = run(process.argv[2], fl, [{pid: 1, resourceClass: "org.kde.konsole"}, {pid: 1234, resourceClass: "org.gnome.Zenity"}]);
  const b = run(process.argv[3], fl, [{pid: 7, resourceClass: "firefox"}], {pid: 9, resourceClass: "cricut design space.exe", minimized: true});
  out.push([a && a.pid, a && a.keepAbove, b && b.pid, b && b.minimized].join(","));
}
console.log(out.join(" | "));
JS
  ok kwin_sim "$(node "$W/kwin-sim.js" "$W/a.js" "$W/b.js")" "1234,true,9,false | 1234,true,9,false | 1234,true,9,false"

  # our Wine vs the system's; graphics after switching
  ok dll_arch_x86 "$(dll_arch "$W/pe-x86.bin")" x86
  ok dll_arch_x64 "$(dll_arch "$W/pe-x64.bin")" x64
  no_ dll_arch_other 'dll_arch "$W/feed.json"'
  printf '00:02.0 VGA compatible controller: Intel Corporation Raptor Lake-P\n01:00.0 3D controller: NVIDIA Corporation AD107GLM\n' >"$W/lspci.txt"
  : >"$STATE"; state_set prefix_wine_bin "$RUNTIMES/11.21-staging/bin"
  no_ igpu_needs_system_dxvk 'grep -qx d3d-igpu <<<"$(available_modes)"'
  state_set graphics_mode d3d-igpu; graphics_after_wine_change; ok d3d_mode_reset "$(graphics_mode)" safe
  state_set graphics_mode vulkan; graphics_after_wine_change; ok vulkan_mode_kept "$(graphics_mode)" vulkan
  ok wine_url_pinned "$WINE_URL" "https://example.invalid/wine-test.tar.xz"
  yes_ wine_sha_pinned '[[ "$(sed -n "s/^WINE_SHA256=\"\([0-9a-f]*\)\"$/\1/p" "$(dirname "$T")/lib/cricut.sh" | wc -c)" == 65 ]]'

  # USB: the udev rule
  r="$(udev_rule_text)"
  has rule_uaccess "$r" 'SUBSYSTEM=="tty", ATTRS{idVendor}=="20d3", TAG+="uaccess"'
  has rule_modemmanager "$r" 'ATTRS{idVendor}=="20d3", ENV{ID_MM_DEVICE_IGNORE}="1"'
  has rule_raw_mode "$r" "ACTION==\"add\", SUBSYSTEM==\"tty\", ATTRS{idVendor}==\"20d3\", RUN+=\"$(stty_path) -F /dev/%k raw -echo -echoe -echok -echoctl -echoke -hupcl\""
  ok rule_only_cricut "$(grep -v '^#' <<<"$r" | grep -vc 'ATTRS{idVendor}=="20d3"')" 0

  # USB: finding the Cricut (fake /sys and /dev)
  mkcricut "$W/u"; SYSFS="$W/u/sys"; DEVROOT="$W/u/devroot"
  ok ports "$(cricut_ports)" "ttyACM0|20D3|0036|0100|X000000A0000|Cricut Inc|Cricut Maker 4|$W/u/devroot/dev/serial/by-id/usb-Cricut_Inc_Cricut_Maker_4_X000000A0000-if00"
  ok ids "$(cricut_ids)" "20D3:0036:X000000A0000"
  yes_ access_ok 'usb_access_ok'
  chmod 000 "$W/u/devroot/dev/ttyACM0"; no_ access_denied 'usb_access_ok'; chmod 644 "$W/u/devroot/dev/ttyACM0"
  : >"$CALLS"; usb_raw_mode
  ok raw_mode "$(cat "$CALLS")" "STTY -F $W/u/devroot/dev/ttyACM0 raw -echo -echoe -echok -echoctl -echoke -hupcl"
  ok reg_str "$(reg_str 'USB\VID_20D3&PID_0036\G1 "q"')" '"USB\\VID_20D3&PID_0036\\G1 \"q\""'
  ok reg_multi "$(reg_multi 'A\B' C)" "41,5c,42,00,43,00,00"

  # USB: the registry bridge
  mkdir -p "$PREFIX/dosdevices"; : >"$W/reg-imports"; : >"$CALLS"
  usb_bridge
  R="$(cat "$W/reg-imports")"
  has bridge_device "$R" '[HKEY_LOCAL_MACHINE\System\CurrentControlSet\Enum\USB\VID_20D3&PID_0036\X000000A0000]'
  has bridge_ports_class "$R" '"ClassGUID"="{4D36E978-E325-11CE-BFC1-08002BE10318}"'
  has bridge_service "$R" '"Service"="usbser"'
  has bridge_portname "$R" $'Device Parameters]\n"PortName"="COM3"'
  ok bridge_interfaces "$(grep -c '^\[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Control\\DeviceClasses\\{[0-9A-F-]*}\\##?#USB#VID_20D3&PID_0036#X000000A0000#{[0-9A-F-]*}\]$' <<<"$R")" 2
  has bridge_usb_iface "$R" 'DeviceClasses\{A5DCBF10-6530-11D2-901F-00C04FB951ED}\##?#USB#VID_20D3&PID_0036#X000000A0000#{A5DCBF10-6530-11D2-901F-00C04FB951ED}]'
  ok bridge_linked "$(grep -c '"Linked"=dword:00000001' <<<"$R")" 2
  has bridge_wine_port "$R" "\"COM3\"=\"$W/u/devroot/dev/serial/by-id/usb-Cricut_Inc_Cricut_Maker_4_X000000A0000-if00\""
  ok bridge_com_link "$(readlink "$PREFIX/dosdevices/com3")" "$W/u/devroot/dev/serial/by-id/usb-Cricut_Inc_Cricut_Maker_4_X000000A0000-if00"
  yes_ bridge_restarts_wine 'grep -q "^wineserver -k" "$CALLS"'
  : >"$W/reg-imports"; : >"$CALLS"; usb_bridge live
  ok bridge_unchanged_no_import "$(wc -c <"$W/reg-imports" | tr -d ' ')" 0
  rm "$W/u/sys/class/tty/ttyACM0"                     # unplugged
  usb_bridge live
  R="$(cat "$W/reg-imports")"
  has unplug_removes_device "$R" '[-HKEY_LOCAL_MACHINE\System\CurrentControlSet\Enum\USB\VID_20D3&PID_0036\X000000A0000]'
  ok unplug_removes_interfaces "$(grep -c '^\[-HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Control\\DeviceClasses' <<<"$R")" 2
  has unplug_removes_port "$R" '"COM3"=-'
  no_ unplug_removes_link '[[ -L "$PREFIX/dosdevices/com3" ]]'
  no_ live_keeps_wine 'grep -q "^wineserver -k" "$CALLS"'
  echo "units: PASS=$PASS FAIL=$FAIL" >"$W/units.result"
)
rm -rf "$D" "$W/pui" "$W/u"   # start the flows from a clean slate
cat "$W/units.result"; read -r _ p f <<<"$(tr '=' ' ' <"$W/units.result" | awk '{print $1, $3, $5}')"; PASS=$((PASS+p)); FAIL=$((FAIL+f))

# ================================================================ B. flows
publish 10.15.111
# --- 1. first setup (nothing to install as root here)
answers "0"                      # welcome: Start
: >"$W/reg-imports"
run setup
ok setup_welcome "$(grep -c '^DIALOG question .*Welcome' "$CALLS")" 1
ok setup_one_progress_window "$(grep -c '^PROGRESS Setting up Cricut Design Space' "$CALLS")" 1
yes_ setup_installed 'grep -q "^WINE install CricutDesignSpace-Install-v10.15.111.exe menubuilder=on" "$CALLS"'
yes_ setup_opens_app 'grep -q "^APP args=\[--disable-gpu --enable-unsafe-swiftshader \]" "$CALLS"'
yes_ setup_no_final_question '! grep -q "Open Cricut Design Space now" "$CALLS"'
ok setup_version "$(grep '^installed_version=' "$D/state")" "installed_version=10.15.111"
yes_ icon_saved '[[ -f "$D/icon.png" ]]'
yes_ our_menu_entry '[[ -f "$XDG_DATA_HOME/applications/cricut-design-space.desktop" ]]'
no_ wine_menu_entry_removed '[[ -e "$XDG_DATA_HOME/applications/wine/Programs/Cricut Design Space.desktop" ]]'
no_ wine_protocol_removed '[[ -e "$XDG_DATA_HOME/applications/wine-protocol-cricut.desktop" ]]'
yes_ shortcut_is_ours 'grep -q "annoying-apps.sh\" cricut launch" "$HOME/Desktop/Cricut Design Space.desktop"'
yes_ app_menubuilder_off 'grep -q "^APP .*overrides=\[winemenubuilder.exe=d\]" "$CALLS"'
yes_ feed_noise_free '! grep -q "% Total" "$TOOL/manager.log"'
# ...on our own Wine, with the fixed Wine parts for the helpers
yes_ setup_wine_downloaded 'grep -q "^CURL https://example.invalid/wine-test.tar.xz" "$CALLS"'
yes_ setup_wine_unpacked '[[ -x "$RT/bin/wine" && -x "$RT/bin/wineserver" ]]'
no_ setup_wine_download_removed '[[ -e "$D/downloads/wine-test.tar.xz" ]]'
yes_ setup_prefix_on_ours 'grep -q "^WINE wineboot --init overrides=\[mscoree,mshtml=\] via=ours" "$CALLS"'
no_ setup_no_second_update 'grep -q "^WINE wineboot -u" "$CALLS"'
ok setup_prefix_wine "$(grep '^prefix_wine=' "$D/state")" "prefix_wine=wine-11.21 (Staging)"
yes_ setup_app_on_ours 'grep -q "^APP .* via=ours$" "$CALLS"'
yes_ dlls_system32 'for n in propsys windows.devices.enumeration gdiplus; do cmp -s "$W/dlls/x64/$n.dll" "$PFX/drive_c/windows/system32/$n.dll" || exit 1; done'
yes_ dlls_syswow64 'for n in propsys windows.devices.enumeration gdiplus; do cmp -s "$W/dlls/x86/$n.dll" "$PFX/drive_c/windows/syswow64/$n.dll" || exit 1; done'
HELP="$PFX/drive_c/users/tester/AppData/Local/Programs/Cricut Design Space/resources/plugins"
yes_ propsys_by_32bit_helper 'cmp -s "$W/dlls/x86/propsys.dll" "$HELP/device-common/propsys.dll"'
yes_ propsys_by_64bit_helper 'cmp -s "$W/dlls/x64/propsys.dll" "$HELP/cricut-device-io/propsys.dll"'
R="$(cat "$W/reg-imports")"
has overrides_helper32 "$R" $'[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\CricutDevice.exe\\DllOverrides]\n"propsys"="native,builtin"\n"windows.devices.enumeration"="native,builtin"\n"gdiplus"="native,builtin"'
has overrides_helper64 "$R" '[HKEY_CURRENT_USER\Software\Wine\AppDefaults\CricutDeviceIO.exe\DllOverrides]'
no_ overrides_not_for_app 'grep -qi "AppDefaults.Cricut Design Space" "$W/reg-imports"'

# --- 2. update offered on launch; desktop shortcut survives the update
publish 10.16.5
sed -i 's/^last_update_check=.*/last_update_check=0/' "$D/state"
answers "0"                      # Update now
run launch
ok update_progress_window "$(grep -c '^PROGRESS Updating Cricut Design Space' "$CALLS")" 1
yes_ update_menubuilder_off 'grep -q "^WINE install CricutDesignSpace-Install-v10.16.5.exe menubuilder=off" "$CALLS"'
ok update_version "$(grep '^installed_version=' "$D/state")" "installed_version=10.16.5"
yes_ update_then_app 'grep -q "^APP " "$CALLS"'
yes_ shortcut_kept 'grep -q "annoying-apps.sh\" cricut launch" "$HOME/Desktop/Cricut Design Space.desktop"'
ok old_installer_removed "$(ls "$D/downloads")" "CricutDesignSpace-Install-v10.16.5.exe"

# --- 3. same day: straight to the app
run launch
ok sameday_no_network "$(grep -c '^CURL' "$CALLS")" 0
ok sameday_app "$(grep -c '^APP ' "$CALLS")" 1

# --- 4. sign-in link: passed to the app, code not written to the log
run launch 'cricut://?code=SECRETCODE'
yes_ link_passed 'grep -q "^APP args=\[--disable-gpu --enable-unsafe-swiftshader cricut://?code=SECRETCODE \]" "$CALLS"'
no_ code_not_logged 'grep -q SECRETCODE "$TOOL/manager.log"'

# --- 5. pasted https sign-in address
answers "0:https://auth.cricut.com/cb?state=1&code=ABC123&x=2" "0"
run fix-login; sleep 1
yes_ fixlogin 'grep -q "cricut://?code=ABC123" "$CALLS"'

# --- 6. already running: closing the dialog just shows it; "Restart it" restarts
( exec -a "Cricut Design Space.exe" sleep 30 ) & fake=$!; sleep 0.3
answers "1"; run launch
ok running_show "$(grep -c '^APP ' "$CALLS"):$(grep -c '^wineserver -k' "$CALLS")" "1:0"
answers "0"; run launch; sleep 0.5
yes_ running_restart 'grep -q "^wineserver -k" "$CALLS"'
kill $fake 2>/dev/null; wait $fake 2>/dev/null

# --- 6b. first start after updating from 1.3 (prefix made with the system's Wine): switch to ours
sed -i '/^prefix_wine/d; /^graphics_mode=/d' "$D/state"; echo "graphics_mode=d3d" >>"$D/state"
( exec -a "Cricut Design Space.exe" sleep 30 ) & fake=$!; sleep 0.3
run launch 'cricut://?code=X1'      # a sign-in while the app still runs on the system's Wine
yes_ link_to_running_wine 'grep -q "^APP args=\[.*cricut://?code=X1 \] .* via=system$" "$CALLS"'
kill $fake 2>/dev/null; wait $fake 2>/dev/null
rm -rf "$D/wine"
rm -f "$PFX/drive_c/windows/system32/propsys.dll"
run launch
ok migrate_window "$(grep -c '^PROGRESS Updating Annoying Apps for Linux' "$CALLS")" 1
yes_ migrate_download 'grep -q "^CURL https://example.invalid/wine-test.tar.xz" "$CALLS"'
yes_ migrate_prefix_update 'grep -q "^WINE wineboot -u overrides=\[mscoree,mshtml=\] via=ours" "$CALLS"'
ok migrate_graphics_reset "$(grep '^graphics_mode=' "$D/state")" "graphics_mode=safe"
yes_ migrate_dlls 'cmp -s "$W/dlls/x64/propsys.dll" "$PFX/drive_c/windows/system32/propsys.dll"'
yes_ migrate_app 'grep -q "^APP args=\[--disable-gpu --enable-unsafe-swiftshader \] .* via=ours$" "$CALLS"'
run launch
ok migrate_once "$(grep -c '^PROGRESS' "$CALLS"):$(grep -c '^WINE wineboot' "$CALLS")" "0:0"

# --- 6c. our Wine can't be downloaded right now: start with the system's, try again next time
rm -rf "$D/wine"; touch "$W/no-wine-download"
run launch
yes_ nowine_starts 'grep -q "^APP .* via=system$" "$CALLS"'
rm -f "$W/no-wine-download"
run launch
yes_ nowine_retried 'grep -q "^APP .* via=ours$" "$CALLS" && [[ -x "$RT/bin/wine" ]]'

# --- 7. graphics mode chosen by hand
answers "0:Graphics card through Vulkan" "1"     # choose; then "Open it now?" -> Not now
run graphics
ok graphics_saved "$(grep '^graphics_mode=' "$D/state")" "graphics_mode=vulkan"
run launch
yes_ graphics_used 'grep -q "^APP args=\[--use-angle=vulkan --disable-gpu-sandbox \]" "$CALLS"'

# --- 8. guided graphics test: No, then "yes" but the GPU fell back, then Yes
printf '00:02.0 VGA compatible controller: Intel Corporation UHD 620\n' >"$W/lspci.txt"
answers "0:Test the graphics card options for me (recommended)" "0" "1" "0" "0" "0" "0"
#        list: test                                             start no  yes info(fallback) yes final-info
: >"$CALLS"; timeout 90 bash "$T" cricut graphics >/dev/null 2>&1
ok gtest_questions "$(grep -c '^DIALOG question <b>Test ' "$CALLS")" 3
yes_ gtest_fallback_info 'grep -q "^DIALOG info It looks fine, but" "$CALLS"'
ok gtest_result "$(grep '^graphics_mode=' "$D/state")" "graphics_mode=opengl"
yes_ gtest_launch_flags 'grep -q "^APP args=\[--use-gl=desktop --disable-gpu-sandbox \]" "$CALLS"'

# --- 9. help report
run report
yes_ report_written '[[ -f "$HOME/Desktop/annoying-apps-help-report.txt" ]]'
yes_ report_graphics 'grep -q "^Graphics mode:   opengl" "$HOME/Desktop/annoying-apps-help-report.txt"'
yes_ report_wine 'grep -q "^Wine (ours):     wine-11.21 (Staging)" "$HOME/Desktop/annoying-apps-help-report.txt"'
yes_ report_dlls 'grep -q "^Installed:       yes, current" "$HOME/Desktop/annoying-apps-help-report.txt"'
yes_ report_rule 'grep -q "^USB rule:        .*: current" "$HOME/Desktop/annoying-apps-help-report.txt"'

# --- 10. repair from the menu (one progress window; Wine's menu builder stays off)
answers "0:Repair (reinstall)" "0" "1"     # menu: repair; confirm; then leave the menu
run menu
ok repair_window "$(grep -c '^PROGRESS Repairing Cricut Design Space' "$CALLS")" 1
yes_ repair_reinstalled 'grep -q "^WINE install CricutDesignSpace-Install-v10.16.5.exe menubuilder=off" "$CALLS"'
yes_ repair_kept_shortcut 'grep -q "annoying-apps.sh\" cricut launch" "$HOME/Desktop/Cricut Design Space.desktop"'

# --- 11. uninstall
answers "0" "0"; run uninstall
no_ uninstalled_data '[[ -e "$D" ]]'
no_ uninstalled_menu '[[ -e "$XDG_DATA_HOME/applications/cricut-design-space.desktop" ]]'
no_ uninstalled_shortcut '[[ -e "$HOME/Desktop/Cricut Design Space.desktop" ]]'
no_ uninstalled_icons 'find "$XDG_DATA_HOME/icons" -iname "*cricut*" | grep -q .'

# ================================================================ C. password / sudo
cat >"$W/stub/sudo" <<'EOF'
#!/bin/bash
W=/tmp/suite; S=0; N=0; V=0; K=0
while [ $# -gt 0 ]; do case "$1" in -S) S=1;; -n) N=1;; -v) V=1;; -k) K=1;; -p) shift;; -*) ;; *) break;; esac; shift; done
mode=$(cat "$W/sudo-mode" 2>/dev/null)
[ "$mode" = notallowed ] && { echo "tester is not in the sudoers file." >&2; exit 1; }
if [ $N = 1 ]; then [ "$mode" = nopass ] && { [ $# -gt 0 ] && exec "$@"; exit 0; }; echo "a password is required" >&2; exit 1; fi
if [ $S = 1 ]; then IFS= read -r pw; [ "$pw" = "s3cret pass|x" ] || { echo "Sorry, try again." >&2; exit 1; }; fi
[ $V = 1 ] && exit 0
exec "$@"
EOF
printf '#!/bin/sh\necho "DNF $*" >>/tmp/suite/calls\n' >"$W/stub/dnf"
printf '#!/bin/sh\necho "USERMOD $*" >>/tmp/suite/calls\n' >"$W/stub/usermod"
printf '#!/bin/sh\necho "PKEXEC $*" >>/tmp/suite/calls\n' >"$W/stub/pkexec"
chmod +x "$W/stub/"*
(
  PASS=0; FAIL=0
  export AAL_SOURCED=1 AAL_MODULE=cricut
  # shellcheck disable=SC1090
  source "$T"
  mkdir -p "$D"
  PKG=dnf; NEEDED_PKGS=(wine zenity); NEEDED_GROUP=dialout
  : >"$CALLS"
  echo pw >"$W/sudo-mode"
  answers "0:wrong" "0:" "0:s3cret pass|x"
  get_admin_rights "Intro"; r=$?
  ok pw_accepted "$r:$ROOT_METHOD" "0:sudo"
  ok pw_asked_three_times "$(grep -c '^DIALOG forms' "$CALLS")" 3
  yes_ pw_retry_note 'grep -q "^DIALOG forms <b>That password didn" "$CALLS"'
  root_run "" >>"$LOG" 2>&1
  yes_ root_dnf 'grep -q "^DNF install -y wine zenity" "$CALLS"'
  yes_ root_usermod 'grep -q "^USERMOD -aG dialout" "$CALLS"'
  no_ pw_not_logged 'grep -q "s3cret" "$LOG"'
  ROOT_PW=""

  : >"$CALLS"; answers "0:bad1" "0:bad2" "0:bad3"
  get_admin_rights "Intro"; r=$?
  ok pw_three_wrong "$r:$(grep -c '^DIALOG forms' "$CALLS"):$(grep -c '^DIALOG error' "$CALLS")" "1:3:1"

  : >"$CALLS"; answers "1"
  get_admin_rights "Intro"; ok pw_cancel "$?" 1

  echo nopass >"$W/sudo-mode"; : >"$CALLS"; answers "0"
  get_admin_rights "Intro"; r=$?
  ok sudo_nopass "$r:$ROOT_METHOD:$(grep -c '^DIALOG forms' "$CALLS")" "0:sudo-nopass:0"

  echo notallowed >"$W/sudo-mode"; : >"$CALLS"; answers "0:anything" "0"
  get_admin_rights "Intro"; r=$?
  ok fallback_pkexec "$r:$ROOT_METHOD" "0:pkexec"
  echo "pw: PASS=$PASS FAIL=$FAIL" >"$W/pw.result"
)
echo "flows: PASS=$PASS FAIL=$FAIL (cumulative)"; cat "$W/pw.result"; read -r _ p f <<<"$(tr '=' ' ' <"$W/pw.result" | awk '{print $1, $3, $5}')"; PASS=$((PASS+p)); FAIL=$((FAIL+f))

# ================================================================ D. USB
# --- 12. setup with a Cricut plugged in: the USB rule comes with the rest (one password)
mkcricut "$W/c"; export AAL_SYSFS="$W/c/sys" AAL_DEVROOT="$W/c/devroot"
echo "# an older rule" >"$AAL_UDEV_RULE"
echo pw >"$W/sudo-mode"; : >"$W/reg-imports"
publish 10.16.5
answers "0:s3cret pass|x"
run setup
RULE="$(AAL_SOURCED=1; AAL_MODULE=cricut; source "$T"; udev_rule_text)"
ok usb_rule_installed "$(cat "$AAL_UDEV_RULE")" "$RULE"
yes_ usb_rule_loaded 'grep -q "^udevadm control --reload-rules" "$CALLS" && grep -q "^udevadm trigger --action=change --subsystem-match=tty" "$CALLS"'
has usb_registered "$(cat "$W/reg-imports")" '[HKEY_LOCAL_MACHINE\System\CurrentControlSet\Enum\USB\VID_20D3&PID_0036\X000000A0000]'
ok usb_com3 "$(readlink "$PFX/dosdevices/com3")" "$W/c/devroot/dev/serial/by-id/usb-Cricut_Inc_Cricut_Maker_4_X000000A0000-if00"
yes_ usb_raw_at_start 'grep -q "^STTY -F $W/c/devroot/dev/ttyACM0 raw -echo" "$CALLS"'
ok usb_seen "$(grep '^usb_seen=' "$D/state")" "usb_seen=20D3:0036:X000000A0000 "
yes_ usb_then_app 'grep -q "^APP .* via=ours$" "$CALLS"'
no_ usb_pw_not_logged 'grep -q "s3cret" "$TOOL/manager.log"'

# --- 13. launching with the Cricut connected and the rule in place asks nothing
: >"$ANS"; run launch
ok usb_launch_quiet "$(grep -c '^DIALOG' "$CALLS"):$(grep -c '^APP ' "$CALLS")" "0:1"

# --- 14. a newer rule: one password question when launching, then the app
echo "# an older rule" >"$AAL_UDEV_RULE"
answers "0:s3cret pass|x"
run launch
ok usb_rule_updated "$(grep -c '^DIALOG forms' "$CALLS"):$(cat "$AAL_UDEV_RULE")" "1:$RULE"
yes_ usb_rule_then_app 'grep -q "^APP " "$CALLS"'

# --- 14b. "Not now": Design Space still opens, and isn't asked again right away; the menu item asks
echo "# an older rule" >"$AAL_UDEV_RULE"
answers "1"; run launch
ok usb_declined "$(grep -c '^DIALOG forms' "$CALLS"):$(grep -c '^APP ' "$CALLS")" "1:1"
: >"$ANS"; run launch
ok usb_declined_remembered "$(grep -c '^DIALOG' "$CALLS"):$(grep -c '^APP ' "$CALLS")" "0:1"
answers "0:s3cret pass|x" "1"; run usb
ok usb_menu_asks "$(grep -c '^DIALOG forms' "$CALLS"):$(cat "$AAL_UDEV_RULE")" "1:$RULE"

# --- 15. the menu item: ready, offers to open Design Space; nothing plugged in: what to check
answers "1"; run usb
yes_ usb_flow_ready 'grep -q "^DIALOG question <b>Cricut Maker 4 is ready</b> (connected as COM3)" "$CALLS"'
( export AAL_SYSFS="$W/nousb/sys" AAL_DEVROOT="$W/nousb/devroot"; answers "0"; run usb )
yes_ usb_flow_none 'grep -q "^DIALOG info <b>No Cricut found" "$CALLS"'

# --- 16. plugged in while Design Space is open: offer a restart once; "Restart" restarts it
( exec -a "Cricut Design Space.exe" sleep 60 ) & fake=$!; sleep 0.3
sed -i 's/^usb_seen=.*/usb_seen=/' "$D/state"
answers "1"; : >"$CALLS"
( AAL_SOURCED=1; AAL_MODULE=cricut; AAL_USB_WATCH_DELAY=0; AAL_USB_WATCH_POLL=1; source "$T"; usb_watch ) >/dev/null 2>&1 &
watch=$!; sleep 3.5
ok usb_watch_offers_restart "$(grep -c '^DIALOG question <b>Your Cricut is connected' "$CALLS")" 1
ok usb_watch_remembers "$(grep '^usb_seen=' "$D/state")" "usb_seen=20D3:0036:X000000A0000 "
answers "0"; sed -i 's/^usb_seen=.*/usb_seen=/' "$D/state"
for _ in $(seq 1 30); do grep -q '^APP ' "$CALLS" && break; sleep 0.5; done
ok usb_watch_restarted "$(grep -c '^DIALOG question <b>Your Cricut is connected' "$CALLS"):$(grep -c '^APP ' "$CALLS")" "2:1"
kill "$fake" "$watch" 2>/dev/null; wait "$fake" "$watch" 2>/dev/null

echo
echo "TOTAL: PASS=$PASS FAIL=$FAIL"
(( FAIL == 0 ))
