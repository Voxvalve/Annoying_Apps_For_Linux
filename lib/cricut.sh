# shellcheck shell=bash disable=SC2034,SC2120,SC2119
# Cricut Design Space: setup, updates, sign-in, USB cutting machines, graphics.
# Loaded by annoying-apps.sh after core.sh and instead of windows.sh, in a
# process of its own ("annoying-apps.sh cricut ..."): it runs on another Wine
# version and has its own versions of several functions.
# It exits with 10 when the person closed a window without starting anything,
# so the main menu knows to come back.

FEED_BASE="https://software.cricut.com/prod/win32-x64"
FEED_URL="$FEED_BASE/latest.json"
DOWNLOAD_PAGE="https://design.cricut.com/"
GUIDE_URL="$REPO_URL/blob/main/docs/cricut.md#if-the-automatic-download-fails"

PREFIX="$CRICUT_HOME/prefix"
DOWNLOADS="$CRICUT_HOME/downloads"
APP_LOG="$CRICUT_HOME/design-space.log"
STATE="$CRICUT_HOME/state"
CRICUT_DESKTOP="cricut-design-space.desktop"
SHORTCUT_NAME="Cricut Design Space.desktop"
UDEV_RULE="${AAL_UDEV_RULE:-/etc/udev/rules.d/70-cricut-linux-manager.rules}"
SYSFS="${AAL_SYSFS:-/sys}"          # (overridable for the test suite)
DEVROOT="${AAL_DEVROOT:-}"

# ----------------------------------------------------------------------------
# System parts: packages, serial-port group and USB rule (needs administrator rights)
# ----------------------------------------------------------------------------
in_group_db()      { id -nG "$USER" 2>/dev/null | tr ' ' '\n' | grep -qx "$1"; }
in_group_session() { id -nG 2>/dev/null | tr ' ' '\n' | grep -qx "$1"; }

NEEDED_PKGS=(); NEEDED_GROUP=""; NEEDED_UDEV=""
check_system() {   # fills NEEDED_*; returns 0 if nothing needs installing
    detect_distro
    NEEDED_PKGS=(); NEEDED_GROUP=""; NEEDED_UDEV=""
    have wine   || NEEDED_PKGS+=(wine)
    have zenity || NEEDED_PKGS+=(zenity)
    have curl   || NEEDED_PKGS+=(curl)
    have xdg-mime || NEEDED_PKGS+=(xdg-utils)
    have update-desktop-database || NEEDED_PKGS+=(desktop-file-utils)
    if [[ -n "$SERIAL_GROUP" ]] && getent group "$SERIAL_GROUP" >/dev/null && ! in_group_db "$SERIAL_GROUP"; then
        NEEDED_GROUP="$SERIAL_GROUP"
    fi
    # The Cricut USB rule (see the USB section), new or changed
    if have udevadm && [[ "$(cat "$UDEV_RULE" 2>/dev/null)" != "$(udev_rule_text)" ]]; then NEEDED_UDEV="$UDEV_RULE"; fi
    (( ${#NEEDED_PKGS[@]} == 0 )) && [[ -z "$NEEDED_GROUP" && -z "$NEEDED_UDEV" ]]
}

# Installs packages, adds the serial-port group and the Cricut USB rule. Runs as root.
ROOT_SCRIPT='
set -e
pkg="$1"; grp="$2"; user="$3"; marker="$4"; udev="$5"; udev_text="$6"; shift 6
# Tell the caller that the password was accepted (used with pkexec)
[ -n "$marker" ] && : > "$marker" 2>/dev/null || true
if [ "$#" -gt 0 ]; then
  case "$pkg" in
    dnf)    dnf install -y "$@" ;;
    pacman) pacman -S --needed --noconfirm "$@" ;;
    *)      echo "No supported package manager" >&2; exit 3 ;;
  esac
fi
if [ -n "$grp" ] && getent group "$grp" >/dev/null 2>&1; then
  usermod -aG "$grp" "$user"
fi
if [ -n "$udev" ] && [ -n "$udev_text" ]; then
  mkdir -p "$(dirname "$udev")"
  printf "%s\n" "$udev_text" > "$udev"
  chmod 644 "$udev"
  udevadm control --reload-rules 2>/dev/null || true
  udevadm trigger --action=change --subsystem-match=tty 2>/dev/null || true
  udevadm settle --timeout=5 2>/dev/null || true
fi
'

root_run() {   # root_run MARKER  (runs ROOT_SCRIPT as root the chosen way)
    local args=("$PKG" "$NEEDED_GROUP" "$USER" "${1:-}" "$NEEDED_UDEV" "$(udev_rule_text)" "${NEEDED_PKGS[@]}")
    case "$ROOT_METHOD" in
        sudo-nopass) sudo -n /bin/bash -c "$ROOT_SCRIPT" cricut-root "${args[@]}" ;;
        sudo)        printf '%s\n' "$ROOT_PW" | sudo -S -k -p '' /bin/bash -c "$ROOT_SCRIPT" cricut-root "${args[@]}" ;;
        pkexec)      pkexec /bin/bash -c "$ROOT_SCRIPT" cricut-root "${args[@]}" ;;
        *)           echo "No way to get administrator rights" >&2; return 1 ;;
    esac
}

NEED_RESTART=0
install_system_parts() {   # install_system_parts WINDOW_TITLE STEP...  (opens the progress window)
    local title="$1" rc; shift
    log "Installing system parts: packages=[${NEEDED_PKGS[*]}] group=[$NEEDED_GROUP] usb-rule=[${NEEDED_UDEV:+yes}] via $ROOT_METHOD"
    if [[ "$ROOT_METHOD" == pkexec ]]; then
        # The system's own password prompt comes first, alone on screen;
        # the progress window appears once the password has been accepted.
        local mdir pid
        mdir="$(mktemp -d)"
        raise_class_bg polkit 90
        root_run "$mdir/ok" >>"$LOG" 2>&1 &
        pid=$!
        while kill -0 "$pid" 2>/dev/null && [[ ! -e "$mdir/ok" ]]; do sleep 0.3; done
        pui_open "$title" "$@"; pui_step 0
        wait "$pid"; rc=$?
        rm -rf "${mdir:?}"
    else
        pui_open "$title" "$@"; pui_step 0
        if [[ -z "$PUI_DIR" ]]; then   # no zenity yet: it's one of the things being installed
            notify "Installing the parts Cricut needs" "This can take a few minutes. A window appears when it's done."
            have kdialog && kdialog --title "$TOOL_NAME" --passivepopup "Installing the parts Cricut needs… This can take a few minutes." 30 &
        fi
        root_run "" >>"$LOG" 2>&1; rc=$?
    fi
    ROOT_PW=""
    log "System parts RC=$rc"
    if [[ "$ROOT_METHOD" == pkexec ]] && (( rc == 126 || rc == 127 )); then
        fail "The password window was closed, or the password wasn't accepted.\n\nPlease try again."
    elif (( rc != 0 )); then
        fail "Installing the parts Cricut needs didn't finish. Is the internet connected?\n\nPlease try again, or save a help report from $TOOL_NAME and send it to whoever helps you."
    fi
    hash -r
    have wine || fail "Wine still isn't installed. Please try again."
    [[ -n "$PUI_DIR" ]] || { pui_open "$title" "$@"; pui_step 1; }
    # Without the USB rule, the new group only works after logging in again
    [[ -n "$NEEDED_GROUP" && ! -f "$UDEV_RULE" ]] && NEED_RESTART=1
    return 0
}

# ----------------------------------------------------------------------------
# Wine
#
# Design Space runs on this manager's own copy of Wine: a portable build of
# Wine Staging (Kron4ek/Wine-Builds), the same version on every computer. Next
# to it go three Wine parts with fixes Design Space needs (wine-dlls/, built
# from the same Wine version and patches/; see README): without them its
# machine helper quits at startup and USB never connects.
# The Wine from the system's packages is still installed: it brings the
# libraries this copy uses.
# ----------------------------------------------------------------------------
WINE_VERSION="11.21"
WINE_URL="https://github.com/Kron4ek/Wine-Builds/releases/download/$WINE_VERSION/wine-$WINE_VERSION-staging-amd64-wow64.tar.xz"
WINE_SHA256="a70a9691c42e35f32bab8a8a2deb8f0321aa3081b393c73575727ca76fa503ab"
WINE_URL="${AAL_WINE_URL:-$WINE_URL}"; WINE_SHA256="${AAL_WINE_SHA256:-$WINE_SHA256}"   # (test suite)
RUNTIMES="$CRICUT_HOME/wine"
RUNTIME="$RUNTIMES/$WINE_VERSION-staging"
HELPER_DLLS="${AAL_HELPER_DLLS:-$HERE/wine-dlls}"
[[ -d "$HELPER_DLLS" || -n "${AAL_HELPER_DLLS:-}" ]] || HELPER_DLLS="$HERE/build/wine-dlls"   # (a git checkout, after ./build-wine-dlls.sh)
HELPER_DLL_NAMES=(propsys windows.devices.enumeration gdiplus)

# The Wine to use: ours, an older copy of ours if the new one couldn't be
# downloaded yet, or (AAL_SYSTEM_WINE=1, or nothing else) the system's.
runtime_dir() {
    [[ -n "${AAL_SYSTEM_WINE:-}" ]] && return 1
    [[ -x "$RUNTIME/bin/wine" ]] && { printf '%s' "$RUNTIME"; return 0; }
    local d
    d="$(find "$RUNTIMES" -mindepth 3 -maxdepth 3 -path '*/bin/wine' -type f 2>/dev/null | sort -V | tail -n1)"
    [[ -n "$d" ]] && { printf '%s' "${d%/bin/wine}"; return 0; }
    return 1
}
runtime_installed() { [[ -n "${AAL_SYSTEM_WINE:-}" || -x "$RUNTIME/bin/wine" ]]; }

wine_env() {
    local rt
    if rt="$(runtime_dir)"; then
        case ":$PATH:" in *":$rt/bin:"*) ;; *) export PATH="$rt/bin:$PATH" ;; esac
    fi
    export WINEPREFIX="$PREFIX"
    export WINEARCH=win64
    export WINEDEBUG="${WINEDEBUG:--all}"
    export DXVK_LOG_PATH=none   # DXVK would otherwise write log files into Design Space's folder
}

# Downloads and unpacks our Wine (about 100 MB; progress shown in the progress window)
install_runtime() {
    runtime_installed && return 0
    local tar="$DOWNLOADS/${WINE_URL##*/}" tmp d
    mkdir -p "$DOWNLOADS" "$RUNTIMES"
    if [[ -f "$tar" ]] && ! sha256_ok "$tar" "$WINE_SHA256"; then rm -f "$tar"; fi
    if [[ ! -f "$tar" ]]; then
        download_file "$WINE_URL" "$tar" || return 1
        if ! sha256_ok "$tar" "$WINE_SHA256"; then
            log "Wine download: checksum mismatch"; rm -f "$tar"; return 1
        fi
    fi
    pui_status "Unpacking"
    tmp="$(mktemp -d "$RUNTIMES/.unpack.XXXXXX")" || return 1
    if ! tar -xJf "$tar" -C "$tmp" --strip-components=1 2>>"$LOG" || [[ ! -x "$tmp/bin/wine" ]]; then
        log "Wine download: couldn't unpack it"; rm -rf "${tmp:?}"; return 1
    fi
    rm -rf "${RUNTIME:?}" && mv "$tmp" "$RUNTIME" || return 1
    rm -f "$tar"
    for d in "$RUNTIMES"/* "$RUNTIMES"/.unpack.*; do   # older copies of ours, unfinished unpacking
        [[ -d "$d" && "$d" != "$RUNTIME" ]] && rm -rf "$d"
    done
    log "Installed Wine $WINE_VERSION (Staging) in $RUNTIME"
    return 0
}

create_prefix() {
    wine_env
    mkdir -p "$PREFIX"
    if [[ ! -f "$PREFIX/system.reg" ]]; then
        WINEDLLOVERRIDES="mscoree,mshtml=" wine wineboot --init || return 1
        wineserver -w
        state_set prefix_wine "$(wine --version 2>/dev/null)"
        state_set prefix_wine_bin "$(dirname "$(command -v wine)")"
    fi
    prepare_prefix || return 1
    wine winecfg -v win10
    wineserver -w
    [[ -f "$PREFIX/system.reg" ]]
}

# After Wine changes (a new copy of ours, or the switch from the system's Wine),
# Wine updates the prefix the first time it runs. Do that here, without Wine's
# Mono/Gecko install prompts, then put the fixed Wine parts back (the update
# replaces them). Design Space must not be running.
prepare_prefix() {
    wine_env
    [[ -f "$PREFIX/system.reg" ]] || return 0
    local ver bin; ver="$(wine --version 2>/dev/null)"; bin="$(dirname "$(command -v wine)")"
    if [[ -n "$ver" && ( "$(state_get prefix_wine)" != "$ver" || "$(state_get prefix_wine_bin)" != "$bin" ) ]]; then
        log "Wine for the prefix: $ver from $bin (was: $(state_get prefix_wine) from $(state_get prefix_wine_bin))"
        wineserver -k 2>/dev/null; wineserver -w 2>/dev/null
        WINEDLLOVERRIDES="mscoree,mshtml=" wine wineboot -u >>"$LOG" 2>&1
        wineserver -w
        [[ "$bin" == "$RUNTIMES"/* && "$(state_get prefix_wine_bin)" != "$RUNTIMES"/* ]] && graphics_after_wine_change
        state_set prefix_wine "$ver"
        state_set prefix_wine_bin "$bin"
    fi
    helper_dlls_ok || install_helper_dlls
    return 0
}

wine_ready() {   # nothing to download or update before starting Design Space?
    runtime_installed || return 1
    wine_env
    [[ "$(state_get prefix_wine)" == "$(wine --version 2>/dev/null)" &&
       "$(state_get prefix_wine_bin)" == "$(dirname "$(command -v wine)")" ]] || return 1
    helper_dlls_ok
}

# Before starting Design Space: gets our Wine if it's missing (the first start
# after updating from 1.3) and brings the prefix up to date, in a progress
# window. Returns 1 if Design Space can't start.
get_wine_ready() {
    wine_ready && return 0
    local own=0 locked=0 switching=1 n=0
    runtime_installed && [[ "$(state_get prefix_wine)" == "$(wine --version 2>/dev/null)" &&
        "$(state_get prefix_wine_bin)" == "$(dirname "$(command -v wine)")" ]] && switching=0
    if [[ -z "$LOCK_FD" ]] && try_lock; then locked=1; fi   # (only release a lock we took here)
    if (( switching )) && app_running; then
        if ! ui_question "Cricut Design Space has to restart once to finish an update of $TOOL_NAME.\n\nSave your project first." "Restart it" "Later"; then
            (( locked )) && release_lock
            return 1
        fi
        stop_app
    fi
    if [[ -z "$PUI_DIR" ]]; then
        own=1
        if runtime_installed; then
            pui_open "Getting Cricut Design Space ready" "Updating Cricut Design Space's settings"
        else
            pui_open "Updating $TOOL_NAME" "Downloading Wine, the Windows compatibility layer (one time, about 100 MB)" \
                "Updating Cricut Design Space's settings"
            pui_step 0
            n=1
        fi
    fi
    if ! runtime_installed && ! install_runtime; then
        if runtime_dir >/dev/null || have wine; then
            log "Couldn't get Wine $WINE_VERSION now; using $(runtime_dir || echo 'the system Wine') this time"
            notify "Couldn't download an update" "Cricut Design Space starts anyway; the update is tried again next time."
        else
            (( own )) && pui_close
            (( locked )) && release_lock
            ui_error "Couldn't download Wine, which Cricut Design Space needs. Is the internet connected?\n\nPlease try again."
            return 1
        fi
    fi
    (( own )) && pui_step "$n"
    pui_run prepare_prefix
    (( own )) && pui_close
    (( locked )) && release_lock
    return 0
}

# --- the fixed Wine parts for Design Space's helpers -------------------------
dll_arch() {   # dll_arch FILE -> x86 / x64 (from the PE header)
    local off m
    off="$(od -An -t u4 -j 60 -N 4 "$1" 2>/dev/null | tr -d ' ')" || return 1
    [[ "$off" =~ ^[0-9]+$ ]] || return 1
    m="$(od -An -t x2 -j $((off + 4)) -N 2 "$1" 2>/dev/null | tr -d ' ')"
    case "$m" in 014c) echo x86 ;; 8664) echo x64 ;; *) return 1 ;; esac
}

helper_exes() {   # Design Space's helper programs (resources/plugins/*/*.exe)
    local exe; exe="$(find_exe)"
    [[ -n "$exe" ]] || return 0
    find "$(dirname "$exe")/resources/plugins" -maxdepth 2 -type f -iname '*.exe' 2>/dev/null | sort
}

helper_dlls_stamp() {   # changes when the DLLs, the helpers or Wine change
    { cat "$HELPER_DLLS"/x86/*.dll "$HELPER_DLLS"/x64/*.dll 2>/dev/null | md5sum
      helper_exes | sed 's|.*/||'; } | md5sum | cut -c1-16
}

helper_dlls_ok() {
    [[ -f "$HELPER_DLLS/x64/propsys.dll" ]] || return 0   # not bundled (plain script): nothing to do
    is_installed || return 0
    [[ "$(state_get helper_dlls)" == "$(helper_dlls_stamp)" ]] || return 1
    local n pair dir
    for pair in system32:x64 syswow64:x86; do
        dir="$PREFIX/drive_c/windows/${pair%%:*}"
        [[ -d "$dir" ]] || continue
        for n in "${HELPER_DLL_NAMES[@]}"; do
            cmp -s "$HELPER_DLLS/${pair##*:}/$n.dll" "$dir/$n.dll" || return 1
        done
    done
}

# Puts the fixed DLLs in the prefix's system folders (where Wine looks for
# them) and next to each helper, and tells Wine to use them for Design Space's
# helpers only; everything else keeps Wine's own versions.
install_helper_dlls() {
    [[ -f "$HELPER_DLLS/x64/propsys.dll" && -f "$HELPER_DLLS/x86/propsys.dll" ]] || { log "Fixed Wine parts aren't bundled; skipped"; return 0; }
    is_installed || return 0
    wine_env
    local n pair dir arch exe reg names=()
    for pair in system32:x64 syswow64:x86; do
        dir="$PREFIX/drive_c/windows/${pair%%:*}"; arch="${pair##*:}"
        [[ -d "$dir" ]] || continue
        for n in "${HELPER_DLL_NAMES[@]}"; do
            cp -f --remove-destination "$HELPER_DLLS/$arch/$n.dll" "$dir/$n.dll" || return 1
        done
    done
    while IFS= read -r exe; do
        arch="$(dll_arch "$exe")" || continue
        cp -f --remove-destination "$HELPER_DLLS/$arch/propsys.dll" "$(dirname "$exe")/propsys.dll" 2>/dev/null
        names+=("$(basename "$exe")")
    done < <(helper_exes)
    reg="$(mktemp "${TMPDIR:-/tmp}/aal-dlls.XXXXXX.reg")" || return 1
    {
        printf 'REGEDIT4\n\n'
        for exe in $(printf '%s\n' "${names[@]}" | sort -u); do
            printf '[HKEY_CURRENT_USER\\Software\\Wine\\AppDefaults\\%s\\DllOverrides]\n' "$exe"
            for n in "${HELPER_DLL_NAMES[@]}"; do printf '"%s"="native,builtin"\n' "$n"; done
            printf '\n'
        done
    } >"$reg"
    if ! wine reg import "$reg" >>"$LOG" 2>&1; then log "Fixed Wine parts: registry import failed"; rm -f "$reg"; return 1; fi
    rm -f "$reg"
    state_set helper_dlls "$(helper_dlls_stamp)"
    log "Fixed Wine parts installed for: ${names[*]:-(no helpers found)}"
}

find_exe() {
    find "$PREFIX/drive_c/users" \
         "$PREFIX/drive_c/Program Files" \
         "$PREFIX/drive_c/Program Files (x86)" \
         -type f -iname 'Cricut Design Space.exe' 2>/dev/null | head -n1
}

is_installed() { [[ -n "$(find_exe)" ]]; }

app_running() { pgrep -f -i 'Cricut Design Space\.exe' >/dev/null 2>&1; }

stop_app() {
    wine_env
    wineserver -k 2>/dev/null
    local _
    for _ in {1..10}; do app_running || return 0; sleep 0.5; done
    pkill -f -i 'Cricut Design Space\.exe' 2>/dev/null
    sleep 1
}

installed_version() {
    local reg v=""
    for reg in "$PREFIX/user.reg" "$PREFIX/system.reg"; do
        [[ -f "$reg" ]] || continue
        v="$(awk '
            /^\[/ { insec = ($0 ~ /CurrentVersion\\\\Uninstall\\\\/); name = ""; ver = ""; next }
            insec && /^"DisplayName"=/    { name = $0 }
            insec && /^"DisplayVersion"=/ { ver = $0 }
            insec && name ~ /Cricut Design Space/ && ver != "" {
                sub(/^"DisplayVersion"="/, "", ver); sub(/"[[:space:]]*$/, "", ver); print ver; exit
            }' "$reg")"
        [[ -n "$v" ]] && break
    done
    [[ -n "$v" ]] || v="$(state_get installed_version)"
    printf '%s' "$v"
}

# ----------------------------------------------------------------------------
# Cricut's update feed
# ----------------------------------------------------------------------------
LATEST_VERSION=""; LATEST_FILE=""; LATEST_HASH=""; FEED_PAUSED="false"

json_str()  { grep -o "\"$1\"[[:space:]]*:[[:space:]]*\"[^\"]*\"" | head -n1 | sed 's/^.*:[[:space:]]*"\(.*\)"$/\1/'; }
json_bool() { grep -o "\"$1\"[[:space:]]*:[[:space:]]*[a-z]*" | head -n1 | sed 's/^.*:[[:space:]]*//'; }

parse_feed() {   # reads JSON on stdin
    local json; json="$(cat)"
    LATEST_VERSION="$(json_str latestVersion <<<"$json")"
    LATEST_FILE="$(json_str latestInstallFile <<<"$json")"
    LATEST_HASH=""
    if [[ "$(json_str latestUpdateFile <<<"$json")" == "$LATEST_FILE" ]]; then
        LATEST_HASH="$(json_str latestUpdateFileHash <<<"$json" | tr 'A-F' 'a-f')"
    fi
    FEED_PAUSED="$(json_bool paused <<<"$json")"
    [[ "$LATEST_FILE" =~ ^[A-Za-z0-9._-]+\.exe$ ]] || { LATEST_FILE=""; return 1; }
    [[ "$LATEST_VERSION" =~ ^[0-9][0-9.]*$ ]] || return 1
}

fetch_feed() {
    local json
    json="$(curl -fsSL --max-time "${1:-15}" "$FEED_URL" 2>>"$LOG")" || { log "Feed fetch failed"; return 1; }
    parse_feed <<<"$json" || { log "Feed parse failed"; return 1; }
    log "Feed: latest=$LATEST_VERSION file=$LATEST_FILE paused=$FEED_PAUSED"
}

verify_hash() {   # verify_hash FILE  (SHA-512 from the feed)
    [[ -n "$LATEST_HASH" ]] || { log "No hash in feed; skipping check"; return 0; }
    local got; got="$(sha512sum "$1" | cut -d' ' -f1)"
    [[ "$got" == "$LATEST_HASH" ]] && { log "SHA-512 OK"; return 0; }
    log "SHA-512 mismatch: got $got expected $LATEST_HASH"
    return 1
}

# get_installer STEP -> prints the installer's path.
# Uses progress-window steps STEP (download) and STEP+1 (check).
get_installer() {
    local step="$1" dest attempt
    [[ -n "$LATEST_FILE" ]] || fetch_feed 20 || true
    if [[ -n "$LATEST_FILE" ]]; then
        dest="$DOWNLOADS/$LATEST_FILE"
        if [[ -s "$dest" ]]; then
            pui_step $((step + 1)) "Using the file downloaded earlier"
            if verify_hash "$dest"; then printf '%s' "$dest"; return 0; fi
            rm -f "$dest"
        fi
        for attempt in 1 2; do
            pui_step "$step" "Version $LATEST_VERSION"
            if download_file "$FEED_BASE/$LATEST_FILE" "$dest"; then
                pui_step $((step + 1))
                if verify_hash "$dest"; then printf '%s' "$dest"; return 0; fi
                rm -f "$dest"
            fi
            log "Download attempt $attempt failed"
        done
    fi

    # Fallback: the person downloads it by hand and picks the file
    pui_status "Waiting for you to pick the installer file"
    ui_question "I couldn't download Cricut Design Space automatically.\n\nYou can download it from Cricut's website instead and then choose the file. On Linux the website hides the Windows version, so it needs a small trick; the guide shows how, step by step (or ask whoever set this up for you).\n\nOpen the guide and Cricut's website?" \
        "Open them" "Cancel" || return 2
    if have xdg-open; then
        xdg-open "$GUIDE_URL" >/dev/null 2>&1 &
        sleep 1
        xdg-open "$DOWNLOAD_PAGE" >/dev/null 2>&1 &
    fi
    ui_info "When the download has finished, click OK and choose the file.\n(It's usually in your Downloads folder and ends in <b>.exe</b>.)"
    local picked=""
    if have zenity; then
        picked="$(Z --file-selection --filename="$HOME/Downloads/" --file-filter='Windows installer | *.exe *.EXE')"
    elif have kdialog; then
        picked="$(kdialog --getopenfilename "$HOME/Downloads" '*.exe *.EXE')"
    fi
    [[ -n "$picked" && -f "$picked" ]] || return 2
    LATEST_VERSION=""
    printf '%s' "$picked"
}

run_installer() {   # run_installer EXE  (runs inside the progress window)
    local inst="$1" overrides="winemenubuilder.exe=d"
    # Let Wine make its menu entries only while we don't have the app's icon
    # yet (they're how we get it); later they'd overwrite our desktop shortcut.
    [[ -f "$CRICUT_HOME/icon.png" ]] || overrides=""
    wine_env
    log "Silent install: $inst"
    pui_run env WINEDLLOVERRIDES="$overrides" bash -c 'wine "$1" /S; wineserver -w' _ "$inst" \
        || log "Silent installer returned non-zero"
    if ! is_installed; then
        log "Silent install didn't work; opening the normal installer"
        pui_pause
        ui_info "The Cricut installer will open now. Please click through it (Next / Install / Finish).\n\nIf Cricut Design Space opens at the end, close it again."
        pui_run env WINEDLLOVERRIDES="$overrides" bash -c 'wine "$1"; wineserver -w' _ "$inst"
        pui_resume
    fi
    is_installed
}

# ----------------------------------------------------------------------------
# Menu entries, icon, sign-in link handler
# ----------------------------------------------------------------------------
# Wine creates its own menu entries, desktop icons and link handlers for
# Windows programs; ours replace them, so remove Wine's (only ones that point
# at our private Wine folder).
remove_wine_duplicates() {
    local d
    if [[ -d "$APP_DIR/wine" ]]; then
        find "$APP_DIR/wine" -type f -name '*.desktop' -print0 2>/dev/null \
            | xargs -0r grep -lZ -F -e "$PREFIX" 2>/dev/null | xargs -0r rm -f
        find "$APP_DIR/wine" -mindepth 1 -type d -empty -delete 2>/dev/null
    fi
    for d in "$APP_DIR" "$(desktop_dir)"; do
        [[ -d "$d" ]] || continue
        find "$d" -maxdepth 1 -type f -name '*.desktop' ! -name "$CRICUT_DESKTOP" \
                -print0 2>/dev/null \
            | xargs -0r grep -lZ -F -e "$PREFIX" 2>/dev/null | xargs -0r rm -f
    done
    return 0
}

pick_icon() {
    local size f
    for size in 256x256 128x128 64x64 48x48 32x32; do
        f="$(find "$XDG_DATA/icons/hicolor/$size/apps" -maxdepth 1 -type f -iname '*cricut*design*space*.png' 2>/dev/null | head -n1)"
        if [[ -n "$f" ]]; then cp -f "$f" "$CRICUT_HOME/icon.png" && return 0; fi
    done
    [[ -f "$CRICUT_HOME/icon.png" ]] && return 0
    [[ -f "$DATA/helper-icon.png" ]] && cp -f "$DATA/helper-icon.png" "$CRICUT_HOME/icon.png"
    return 0
}

write_desktop_files() {   # write_desktop_files [shortcut]  ("shortcut" also puts one on the desktop)
    mkdir -p "$APP_DIR"
    local icon="applications-graphics"
    [[ -f "$CRICUT_HOME/icon.png" ]] && icon="$CRICUT_HOME/icon.png"

    cat >"$APP_DIR/$CRICUT_DESKTOP" <<EOF
[Desktop Entry]
Type=Application
Name=Cricut Design Space
GenericName=Cutting machine software
Comment=Design and cut with your Cricut
Exec="$INSTALLED_TOOL" cricut launch %u
Icon=$icon
Terminal=false
Categories=Graphics;
MimeType=x-scheme-handler/cricut;
StartupWMClass=cricut design space.exe
StartupNotify=true
Actions=update;fixlogin;helper;

[Desktop Action update]
Name=Check for updates
Exec="$INSTALLED_TOOL" cricut update

[Desktop Action fixlogin]
Name=Sign-in not working?
Exec="$INSTALLED_TOOL" cricut fix-login

[Desktop Action helper]
Name=$TOOL_NAME
Exec="$INSTALLED_TOOL" menu
EOF

    # Desktop shortcut: created during setup; afterwards only kept up to date
    # (so it doesn't come back if it was deleted on purpose)
    local desk; desk="$(desktop_dir)"
    if [[ -d "$desk" ]] && [[ "${1:-}" == shortcut || -f "$desk/$SHORTCUT_NAME" ]]; then
        cp -f "$APP_DIR/$CRICUT_DESKTOP" "$desk/$SHORTCUT_NAME"
        chmod +x "$desk/$SHORTCUT_NAME"
        have gio && gio set "$desk/$SHORTCUT_NAME" metadata::trusted true 2>/dev/null
    fi

    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    have xdg-mime && xdg-mime default "$CRICUT_DESKTOP" x-scheme-handler/cricut
    log "Desktop entries written; cricut:// -> $(xdg-mime query default x-scheme-handler/cricut 2>/dev/null)"
    return 0
}

integrate() {   # integrate [shortcut]
    integrate_tool
    remove_wine_duplicates
    pick_icon
    write_desktop_files "${1:-}"
}

# ----------------------------------------------------------------------------
# Graphics modes
#
# Design Space is built on Chromium (Electron). By default it draws through
# Direct3D 11 and Windows' DirectComposition, which Wine doesn't fully support,
# so the window can stay invisible. Safe mode switches the graphics card off
# (always works); the other modes try ways around DirectComposition that still
# use the graphics card. "graphics test" tries them one by one.
# ----------------------------------------------------------------------------
GRAPHICS_MODES=(safe vulkan canvas opengl d3d d3d-igpu default)

graphics_label() {
    case "$1" in
        safe)     echo "Safe mode (always works, no graphics card)" ;;
        vulkan)   echo "Graphics card through Vulkan" ;;
        canvas)   echo "Graphics card for drawing only" ;;
        opengl)   echo "Graphics card through OpenGL" ;;
        d3d)      echo "Graphics card through Direct3D" ;;
        d3d-igpu) echo "Built-in graphics through Direct3D" ;;
        default)  echo "Standard Windows settings" ;;
        *)        echo "$1" ;;
    esac
}

graphics_flags() {   # Chromium switches for a mode, one per line
    case "$1" in
        safe)         printf '%s\n' --disable-gpu --enable-unsafe-swiftshader ;;
        vulkan)       printf '%s\n' --use-angle=vulkan --disable-gpu-sandbox ;;
        canvas)       printf '%s\n' --disable-gpu-compositing --disable-gpu-sandbox ;;
        opengl)       printf '%s\n' --use-gl=desktop --disable-gpu-sandbox ;;
        d3d|d3d-igpu) printf '%s\n' --disable-direct-composition --disable-gpu-sandbox ;;
        *)            : ;;
    esac
}

graphics_mode() {   # the mode in use (older versions stored "safe_graphics=on/off")
    local m; m="$(state_get graphics_mode)"
    if [[ -z "$m" ]]; then
        if [[ "$(state_get safe_graphics)" == off ]]; then m=default; else m=safe; fi
    fi
    case " ${GRAPHICS_MODES[*]} " in *" $m "*) ;; *) m=safe ;; esac
    printf '%s' "$m"
}


igpu_vendor() {   # "Intel"/"AMD" on laptops with built-in + NVIDIA graphics, else nothing
    local g; g="$(gpu_list)"
    grep -qi nvidia <<<"$g" || return 0
    if grep -qi intel <<<"$g"; then echo Intel
    elif grep -v -i nvidia <<<"$g" | grep -qiE 'amd|ati'; then echo AMD
    fi
}

uses_our_wine() { [[ "$(state_get prefix_wine_bin)" == "$RUNTIMES"/* ]]; }

available_modes() {   # modes that make sense on this computer
    local m
    for m in "${GRAPHICS_MODES[@]}"; do
        # picking the built-in graphics works through DXVK, which only the system's Wine may have
        [[ "$m" == d3d-igpu ]] && { [[ -z "$(igpu_vendor)" ]] || uses_our_wine; } && continue
        echo "$m"
    done
}

# Moving from the system's Wine to ours: the Direct3D modes ran on the system's
# DXVK (Fedora and Nobara include it), which ours doesn't have. Go back to the
# mode that always works; the graphics test finds the best one again.
graphics_after_wine_change() {
    case "$(graphics_mode)" in
        d3d|d3d-igpu|default)
            log "Graphics mode $(graphics_mode) depended on the system's Wine; back to safe"
            state_set graphics_mode safe ;;
    esac
}

app_log_shows_gpu_failure() {   # did Chromium give up on the graphics card?
    grep -qiE 'GPU process (exited unexpectedly|isn.t usable)|Exiting GPU process|GPU process crashed|GL is disabled|(eglInitialize|GLDisplayEGL::Initialize|Display::initialize).*(fail|error)|Failed to create shared context|ContextResult::kFatalFailure' \
        "$APP_LOG" 2>/dev/null
}

# ----------------------------------------------------------------------------
# USB: letting Design Space find and talk to the Cricut
#
# Cricut machines talk over USB as a plain serial device (USB CDC-ACM), which
# Linux shows as /dev/ttyACM0. Getting Design Space to use it takes four things:
#  1. Permission: a udev rule lets whoever is logged in use the port (no group,
#     no restart), keeps ModemManager from probing it, and switches it to raw
#     mode: Linux opens serial ports in terminal mode, which garbles Design
#     Space's binary protocol.
#  2. Finding it: Design Space doesn't scan COM ports. It asks Windows for a USB
#     device with Cricut's vendor ID (20D3) and reads that device's PortName.
#     Wine doesn't describe serial devices that way, so the bridge below maps a
#     COM port to the Cricut (Wine's HKLM\Software\Wine\Ports) and adds the
#     registry entries Windows would have.
#  3. The helper: Design Space hands the connection to a helper program that
#     quits under stock Wine before it ever opens the port; the fixed Wine parts
#     (see the Wine section) keep it running.
#  4. Timing: Design Space looks for machines when it starts, so a Cricut that is
#     plugged in later needs a restart of Design Space (we offer one).
# ----------------------------------------------------------------------------
CRICUT_VID="20d3"
PORTS_CLASS="{4D36E978-E325-11CE-BFC1-08002BE10318}"
USB_DEVICE_IFACE="{A5DCBF10-6530-11D2-901F-00C04FB951ED}"
COMPORT_IFACE="{86E0D1E0-8089-11D0-9CE4-08003E301F73}"
USB_FIRST_COM=3
USB_WATCH_DELAY="${AAL_USB_WATCH_DELAY:-8}"; USB_WATCH_POLL="${AAL_USB_WATCH_POLL:-3}"   # seconds
RAW_MODE_FLAGS="raw -echo -echoe -echok -echoctl -echoke -hupcl"

stty_path() { if [[ -x /usr/bin/stty ]]; then echo /usr/bin/stty; else echo /bin/stty; fi; }

udev_rule_text() {   # (unchanged since Cricut Linux Manager 1.4, so nobody has to type a password again)
    printf '%s\n' \
        "# Installed by Cricut Linux Manager, for Cricut cutting machines (USB vendor 20d3):" \
        "# lets the person using this computer use them over USB (no group or restart needed)," \
        "# keeps ModemManager from probing them, and puts their serial port in raw mode, since" \
        "# Cricut Design Space talks to them in a binary protocol that terminal mode garbles." \
        'ATTRS{idVendor}=="20d3", ENV{ID_MM_DEVICE_IGNORE}="1"' \
        'SUBSYSTEM=="tty", ATTRS{idVendor}=="20d3", TAG+="uaccess"' \
        "ACTION==\"add\", SUBSYSTEM==\"tty\", ATTRS{idVendor}==\"20d3\", RUN+=\"$(stty_path) -F /dev/%k $RAW_MODE_FLAGS\""
}

usb_dev_dir() {   # usb_dev_dir TTY -> sysfs folder of the USB device behind a tty
    local d
    d="$(readlink -f "$SYSFS/class/tty/$1/device" 2>/dev/null)" || return 1
    while [[ -n "$d" && "$d" != "/" && "$d" != "$SYSFS" ]]; do
        [[ -f "$d/idVendor" ]] && { printf '%s' "$d"; return 0; }
        d="$(dirname "$d")"
    done
    return 1
}

sysattr() { tr -d '\n\r' <"$1/$2" 2>/dev/null; }

# One line per connected Cricut serial port: tty|VID|PID|REV|serial|manufacturer|product|device path
cricut_ports() {
    local t name dev vid mfg prod path link
    for t in "$SYSFS"/class/tty/ttyACM* "$SYSFS"/class/tty/ttyUSB*; do
        [[ -e "$t" ]] || continue
        name="${t##*/}"
        dev="$(usb_dev_dir "$name")" || continue
        vid="$(sysattr "$dev" idVendor)"
        mfg="$(sysattr "$dev" manufacturer)"; prod="$(sysattr "$dev" product)"
        [[ "${vid,,}" == "$CRICUT_VID" || "$mfg $prod" == *[Cc]ricut* ]] || continue
        path="$DEVROOT/dev/$name"
        for link in "$DEVROOT"/dev/serial/by-id/*; do
            if [[ -L "$link" && "$(readlink -f "$link")" == "$(readlink -f "$path")" ]]; then path="$link"; break; fi
        done
        printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$name" "${vid^^}" "$(sysattr "$dev" idProduct | tr a-f A-F)" \
            "$(sysattr "$dev" bcdDevice | tr a-f A-F)" "$(sysattr "$dev" serial)" \
            "${mfg//[\"\\|]/}" "${prod//[\"\\|]/}" "$path"
    done
}

cricut_ids() {   # one word per connected Cricut: VID:PID:serial (stays the same across power cycles)
    local tty vid pid _r serial _
    while IFS='|' read -r tty vid pid _r serial _; do
        [[ -n "$tty" ]] && printf '%s:%s:%s\n' "$vid" "$pid" "${serial:-$tty}"
    done < <(cricut_ports)
}

usb_access_ok() {   # can we open every connected Cricut port?
    local tty _
    while IFS='|' read -r tty _; do
        [[ -n "$tty" ]] || continue
        [[ -r "$DEVROOT/dev/$tty" && -w "$DEVROOT/dev/$tty" ]] || return 1
    done < <(cricut_ports)
    return 0
}

# Raw mode for the Cricut's port. The udev rule does this whenever the machine
# appears; doing it here too covers a missing rule.
usb_raw_mode() {
    local tty _ flags
    read -r -a flags <<<"$RAW_MODE_FLAGS"
    while IFS='|' read -r tty _; do
        [[ -n "$tty" && -w "$DEVROOT/dev/$tty" ]] || continue
        stty -F "$DEVROOT/dev/$tty" "${flags[@]}" 2>/dev/null || log "USB: couldn't switch $tty to raw mode"
    done < <(cricut_ports)
}

reg_str() { local v="${1//\\/\\\\}"; printf '"%s"' "${v//\"/\\\"}"; }   # quoted .reg string
reg_multi() {   # reg_multi STRING... -> REGEDIT4 hex(7) data
    { printf '%s\0' "$@"; printf '\0'; } | od -An -v -tx1 | tr -s ' \n' ',' | sed 's/^,//; s/,$//'
}

# Writes the registry for the connected Cricut ports (and removes what we wrote
# for ports that are gone). "live" = Design Space is running: Wine isn't
# restarted, the COM link is made directly instead.
usb_bridge() {   # usb_bridge [live]
    local live="${1:-}" ports=() sig line n=$USB_FIRST_COM reg keys=() coms=() k c g
    local tty vid pid rev serial mfg prod path inst dev name ifname
    mapfile -t ports < <(cricut_ports)
    sig="$(printf '%s\n' "${ports[@]}" | md5sum | cut -c1-16)"
    [[ "$sig" == "$(state_get usb_sig)" ]] && return 0
    if (( ${#ports[@]} == 0 )) && [[ -z "$(state_get usb_keys)$(state_get usb_coms)" ]]; then
        state_set usb_sig "$sig"; return 0
    fi
    wine_env
    reg="$(mktemp "${TMPDIR:-/tmp}/aal-usb.XXXXXX.reg")" || return 1
    {
        printf 'REGEDIT4\n\n'
        # forget the ports written last time
        for k in $(state_get usb_keys | tr ';' ' '); do
            printf '[-HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Enum\\%s]\n\n' "${k//\//\\}"
            for g in "$USB_DEVICE_IFACE" "$COMPORT_IFACE"; do
                printf '[-HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Control\\DeviceClasses\\%s\\##?#%s#%s]\n\n' "$g" "${k//\//#}" "$g"
            done
        done
        if [[ -n "$(state_get usb_coms)" ]]; then
            printf '[HKEY_LOCAL_MACHINE\\Software\\Wine\\Ports]\n'
            for c in $(state_get usb_coms | tr ';' ' '); do printf '"%s"=-\n' "$c"; done
            printf '\n'
        fi
        for line in "${ports[@]}"; do
            IFS='|' read -r tty vid pid rev serial mfg prod path <<<"$line"
            inst="$(printf '%s' "$serial" | tr -cd 'A-Za-z0-9')"
            [[ -n "$inst" ]] || inst="CLM$n"
            dev="USB\\VID_${vid}&PID_${pid}"
            name="${prod:-Cricut} (COM$n)"
            keys+=("USB/VID_${vid}&PID_${pid}/$inst"); coms+=("COM$n")
            printf '[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Enum\\%s\\%s]\n' "$dev" "$inst"
            printf '"ClassGUID"=%s\n' "$(reg_str "$PORTS_CLASS")"
            printf '"Class"="Ports"\n'
            printf '"Service"="usbser"\n'
            printf '"DeviceDesc"=%s\n' "$(reg_str "${prod:-USB Serial Device}")"
            printf '"FriendlyName"=%s\n' "$(reg_str "$name")"
            printf '"Mfg"=%s\n' "$(reg_str "${mfg:-Cricut}")"
            printf '"HardwareID"=hex(7):%s\n' "$(reg_multi "$dev&REV_${rev:-0000}" "$dev")"
            printf '"CompatibleIDs"=hex(7):%s\n' "$(reg_multi 'USB\Class_02&SubClass_02&Prot_01' 'USB\Class_02&SubClass_02' 'USB\Class_02')"
            printf '"LocationInformation"="Port_#0001.Hub_#0001"\n'
            printf '"ConfigFlags"=dword:00000000\n\n'
            printf '[HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Enum\\%s\\%s\\Device Parameters]\n' "$dev" "$inst"
            printf '"PortName"="COM%s"\n\n' "$n"
            # the device seen as a USB device and as a COM port, both present
            for g in "$USB_DEVICE_IFACE" "$COMPORT_IFACE"; do
                ifname="USB#VID_${vid}&PID_${pid}#$inst#$g"
                k="HKEY_LOCAL_MACHINE\\System\\CurrentControlSet\\Control\\DeviceClasses\\$g\\##?#$ifname"
                printf '[%s]\n"DeviceInstance"=%s\n\n' "$k" "$(reg_str "$dev\\$inst")"
                printf '[%s\\#]\n"SymbolicLink"=%s\n\n' "$k" "$(reg_str "\\\\?\\$ifname")"
                printf '[%s\\#\\Control]\n"Linked"=dword:00000001\n\n' "$k"
            done
            printf '[HKEY_LOCAL_MACHINE\\Software\\Wine\\Ports]\n"COM%s"=%s\n\n' "$n" "$(reg_str "$path")"
            n=$((n + 1))
        done
    } >"$reg"
    log "USB: ${#ports[@]} Cricut port(s): ${ports[*]:-none}"
    if ! wine reg import "$reg" >>"$LOG" 2>&1; then
        log "USB: registry import failed"; rm -f "$reg"; return 1
    fi
    rm -f "$reg"
    # COM links: remove ours that are gone, make the new ones right away
    mkdir -p "$PREFIX/dosdevices"
    for c in $(state_get usb_coms | tr ';' ' '); do rm -f "$PREFIX/dosdevices/${c,,}"; done
    n=$USB_FIRST_COM
    for line in "${ports[@]}"; do
        IFS='|' read -r tty vid pid rev serial mfg prod path <<<"$line"
        ln -sfn "$path" "$PREFIX/dosdevices/com$n"
        n=$((n + 1))
    done
    # Wine reads its port list when it starts; restart it so it maps the new ports itself
    [[ -z "$live" ]] && { wineserver -k 2>/dev/null; wineserver -w 2>/dev/null; }
    state_set usb_sig "$sig"
    state_set usb_keys "$(IFS=';'; echo "${keys[*]}")"
    state_set usb_coms "$(IFS=';'; echo "${coms[*]}")"
    return 0
}

# Set up the USB side right before Design Space starts
usb_prepare_start() {
    usb_bridge
    usb_raw_mode
    state_set usb_seen "$(cricut_ids | tr '\n' ' ')"   # the machines this Design Space session can see
}

usb_watch() {   # (background) keeps the bridge current while Design Space runs (plugging in later)
    exec {USBW_FD}>"$CRICUT_HOME/.usb-watch"
    flock -n "$USBW_FD" || return 0
    local id new seen prev cur
    prev="$(cricut_ports)"
    sleep "$USB_WATCH_DELAY"
    while app_running; do
        cur="$(cricut_ports)"
        if [[ "$cur" != "$prev" ]]; then
            usb_bridge live
            usb_raw_mode   # a machine switched off and on comes back in terminal mode
            prev="$cur"
        fi
        if [[ -n "$cur" ]]; then
            # A Cricut this Design Space session hasn't seen: it only looks for machines when it starts
            new=""; seen=" $(state_get usb_seen) "
            for id in $(cricut_ids); do [[ "$seen" == *" $id "* ]] || new="$id"; done
            if [[ -n "$new" ]]; then
                state_set usb_seen "$(cricut_ids | tr '\n' ' ')"
                log "USB: $new plugged in while Design Space is open"
                if usb_fix_access && ui_question "<b>Your Cricut is connected.</b>\n\nCricut Design Space looks for machines when it starts, so it needs a quick restart to find this one.\n\nSave your project first." \
                        "Restart Design Space" "Not now"; then
                    exec {USBW_FD}>&-   # the new session starts its own watcher
                    restart_app
                    return 0
                fi
            fi
        fi
        sleep "$USB_WATCH_POLL"
    done
}

# Lets this computer's user use the Cricut (the udev rule; works without a restart).
# "auto" = asked by itself when Design Space starts: not again for an hour after "Not now".
usb_fix_access() {   # usb_fix_access [auto]
    local auto="${1:-}" last
    check_system
    NEEDED_PKGS=()   # only the USB parts
    [[ -z "$NEEDED_UDEV" ]] && usb_access_ok && return 0
    if [[ -n "$auto" ]]; then
        last="$(state_get usb_declined_at)"
        (( $(date +%s) - ${last:-0} < 3600 )) && return 1
    fi
    [[ -n "$NEEDED_UDEV" || -n "$NEEDED_GROUP" ]] || NEEDED_UDEV="$UDEV_RULE"
    log "USB: setting up the Cricut's permission and port settings (rule: ${NEEDED_UDEV:+update}, access: $(usb_access_ok && echo yes || echo no))"
    if ! get_admin_rights "<b>Your Cricut is connected.</b> Linux needs a one-time setting so Cricut Design Space can use it over USB." "Allow"; then
        state_set usb_declined_at "$(date +%s)"
        return 1
    fi
    local rc
    root_run "" >>"$LOG" 2>&1; rc=$?
    ROOT_PW=""
    log "USB permission step RC=$rc"
    sleep 1
    usb_raw_mode
    if usb_access_ok; then
        return 0
    elif in_group_db "${SERIAL_GROUP:-dialout}"; then
        ui_info "Almost there: <b>restart the computer once</b>, then Cricut Design Space can use your Cricut."
        return 1
    fi
    ui_error "The permission couldn't be set. Please save a help report from $TOOL_NAME."
    return 1
}

usb_flow() {   # menu: "Cricut not connecting over USB?"
    is_installed || { ui_error "Cricut Design Space isn't set up yet."; return 1; }
    local ports
    ports="$(cricut_ports)"
    if [[ -z "$ports" ]]; then
        ui_info "<b>No Cricut found on the USB cable.</b>\n\n• Is the Cricut switched on?\n• Is the cable plugged in at both ends? Use the cable that came with the Cricut: some cables only charge.\n• Try another USB port on the computer.\n\nThen choose this again."
        return 0
    fi
    usb_fix_access || return 0
    get_wine_ready || return 0
    local prod com
    prod="$(head -n1 <<<"$ports" | cut -d'|' -f7)"
    if app_running; then
        usb_bridge live; usb_raw_mode
        com="$(state_get usb_coms | cut -d';' -f1)"
        if ui_question "<b>${prod:-Your Cricut} is ready</b> (connected as ${com:-a COM port}).\n\nCricut Design Space looks for machines when it starts, so restart it now to connect. Save your project first." \
                "Restart Design Space" "Not now"; then
            restart_app
        fi
    else
        usb_bridge
        com="$(state_get usb_coms | cut -d';' -f1)"
        ui_question "<b>${prod:-Your Cricut} is ready</b> (connected as ${com:-a COM port}).\n\nOpen Cricut Design Space now?" "Open it" "Not now" && start_app_bg
    fi
    return 0
}

# ----------------------------------------------------------------------------
# Running the app
# ----------------------------------------------------------------------------
run_app() {   # run_app [ARGS...]  -> this process becomes Design Space
    local exe; exe="$(find_exe)"
    [[ -n "$exe" ]] || { ui_error "Cricut Design Space isn't installed yet."; return 1; }
    local running=0
    app_running && running=1
    if (( ! running )); then
        get_wine_ready || return 1
        [[ -n "$(cricut_ports)" ]] && usb_fix_access auto   # a Cricut is plugged in: can we use it?
    fi
    wine_env
    if (( running )); then
        # Hand the arguments (a sign-in link) to the running app, with the Wine it runs on
        local b; b="$(state_get prefix_wine_bin)"
        [[ -n "$b" ]] || b="$(dirname "$(PATH="$ORIG_PATH" command -v wine || echo /usr/bin/wine)")"
        [[ -x "$b/wine" ]] && export PATH="$b:$PATH"
    fi
    local mode flags=() user_args=() what
    mode="${AAL_GRAPHICS_OVERRIDE:-$(graphics_mode)}"
    mapfile -t flags < <(graphics_flags "$mode")
    read -r -a user_args <<<"${CRICUT_EXTRA_ARGS:-}"
    flags+=("${user_args[@]}")
    if [[ "$mode" == d3d-igpu ]]; then
        DXVK_FILTER_DEVICE_NAME="$(igpu_vendor)"; export DXVK_FILTER_DEVICE_NAME
    fi
    # Wine's menu builder would add its own entries and link handlers; ours are enough
    export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}winemenubuilder.exe=d"
    what=""; [[ $# -gt 0 ]] && what=" (with a sign-in link)"
    log "Launching Design Space — graphics: $mode${flags[*]:+ [${flags[*]}]}$what"
    cd "$(dirname "$exe")" || return 1
    if (( ! running )); then
        usb_prepare_start            # make a connected Cricut visible to Design Space
        bg usb_watch                 # ...and one plugged in later
        # Keep the app log small: start a new one when starting fresh
        [[ -f "$APP_LOG" ]] && mv -f "$APP_LOG" "$APP_LOG.old"
    fi
    [[ -n "${AAL_NO_APP_RAISE:-}" ]] || raise_class_bg "cricut design space" 90
    release_lock
    # (Electron crashes at startup if stdin/stdout/stderr aren't real files)
    exec wine "$exe" "${flags[@]}" "$@" </dev/null >>"$APP_LOG" 2>&1
}

start_app_bg() { ( release_lock; run_app "$@" ) </dev/null >/dev/null 2>&1 & }

restart_app() { stop_app; start_app_bg; }

# ----------------------------------------------------------------------------
# Flows
# ----------------------------------------------------------------------------
INTRO="<big><b>Welcome!</b></big>\n\nThis sets up <b>Cricut Design Space</b> on this computer.\nIt takes about 5–10 minutes and needs an internet connection."

setup_flow() {
    take_lock
    log "==== Setup started (manager $TOOL_VERSION) ===="
    local need_root=0
    check_system || need_root=1
    if (( need_root )); then
        if (( ${#NEEDED_PKGS[@]} > 0 )) && [[ -z "$PKG" ]]; then
            ui_error "This computer ($(esc "$DISTRO_NAME")) isn't one I know how to set up automatically.\n\nPlease install these first: ${NEEDED_PKGS[*]}"
            exit 1
        fi
        get_admin_rights "$INTRO" || exit 10
    else
        ui_question "$INTRO\n\nReady to start?" "Start" "Not now" || exit 10
    fi

    local title="Setting up Cricut Design Space" steps=() s=0
    (( need_root )) && steps+=("Installing the parts Cricut needs")
    steps+=("Downloading Wine, the Windows compatibility layer" "Preparing Wine" "Downloading Cricut Design Space"
            "Checking the download" "Installing Cricut Design Space" "Adding it to your app menu")
    if (( need_root )); then
        install_system_parts "$title" "${steps[@]}"
        s=1
    else
        pui_open "$title" "${steps[@]}"
    fi

    pui_step "$s"
    install_runtime || fail "Couldn't download Wine (the Windows compatibility layer). Please check the internet connection and try again."
    s=$((s + 1))
    pui_step "$s"
    pui_run create_prefix || fail "Setting up Wine (the Windows compatibility layer) didn't work.\n\nPlease try again, or save a help report from $TOOL_NAME."
    s=$((s + 1))

    fetch_feed 20 || true
    local inst rc
    inst="$(get_installer "$s")"; rc=$?
    if (( rc == 2 )); then pui_close; exit 0; fi
    (( rc == 0 )) && [[ -n "$inst" ]] || fail "Couldn't get the Cricut installer. Please check the internet connection and try again."
    s=$((s + 2))

    pui_step "$s"
    run_installer "$inst" || fail "Cricut Design Space didn't install correctly.\n\nPlease run this again, or save a help report from $TOOL_NAME."
    pui_run install_helper_dlls
    local v; v="$(installed_version)"; [[ -n "$v" ]] || v="${LATEST_VERSION:-unknown}"
    state_set installed_version "$v"
    state_set last_update_check "$(date +%s)"
    s=$((s + 1))

    pui_step "$s"
    integrate shortcut
    log "Setup finished, version $v"

    local where="your app menu" usb=""
    [[ -f "$(desktop_dir)/$SHORTCUT_NAME" ]] && where="your app menu and on your desktop"
    if (( NEED_RESTART )); then
        usb=$'\n'"Before cutting with the USB cable, restart the computer once."
    fi
    pui_done "All done! Opening Cricut Design Space…" \
        "You'll find Cricut Design Space in $where.$usb"$'\n'"When you sign in, your web browser opens. If it asks to open Cricut Design Space, allow it."
    notify "Cricut Design Space is ready" "You'll find it in $where.$usb"
    sleep 6
    pui_close
    run_app
}

maybe_update() {   # maybe_update [force]
    local force="${1:-}" now last
    now="$(date +%s)"; last="$(state_get last_update_check)"; last="${last:-0}"
    if [[ -z "$force" ]] && (( now - last < UPDATE_CHECK_INTERVAL )); then return 0; fi

    if ! fetch_feed "$([[ -n "$force" ]] && echo 20 || echo 6)"; then
        [[ -n "$force" ]] && ui_error "Couldn't check for updates. Is the internet connected?"
        return 0
    fi
    state_set last_update_check "$now"
    [[ "$FEED_PAUSED" == "true" && -z "$force" ]] && return 0

    local cur; cur="$(installed_version)"
    if version_gt "$LATEST_VERSION" "$cur"; then
        ui_question "A new version of Cricut Design Space is available.\n\nYou have: ${cur:-unknown}\nNew version: $LATEST_VERSION\n\nUpdate now? It takes a few minutes." \
            "Update now" "Later" || return 0
        ( do_update )
    elif [[ -n "$force" ]]; then
        ui_info "You're up to date! 🎉\n\nCricut Design Space $cur is the newest version."
    fi
}

do_update() {   # runs in a subshell: "fail" ends only the update
    trap 'pui_close' EXIT
    if app_running; then
        ui_question "Cricut Design Space is open. It has to close before updating.\n\nSave your project first, then click \"Close it and update\"." \
            "Close it and update" "Cancel" || return 0
        stop_app
    fi
    get_wine_ready || return 0
    pui_open "Updating Cricut Design Space" "Downloading the new version" "Checking the download" "Installing it"
    local inst rc v
    inst="$(get_installer 0)"; rc=$?
    if (( rc == 2 )); then pui_close; return 0; fi
    (( rc == 0 )) && [[ -n "$inst" ]] || fail "The update couldn't be downloaded. Please try again later."
    pui_step 2
    run_installer "$inst" || fail "The update didn't install correctly. Your previous version may still work.\n\nIf it doesn't, use Repair in $TOOL_NAME."
    pui_run install_helper_dlls
    v="$(installed_version)"; state_set installed_version "${v:-$LATEST_VERSION}"
    remove_wine_duplicates; pick_icon; write_desktop_files
    find "$DOWNLOADS" -maxdepth 1 -type f -name '*.exe' ! -name "$(basename "$inst")" -delete 2>/dev/null
    pui_done "Updated!" "Cricut Design Space ${v:-$LATEST_VERSION} is installed."
    notify "Cricut Design Space updated" "Version ${v:-$LATEST_VERSION} is installed."
    sleep 3
    pui_close
}

check_all_updates() {
    tool_set last_tool_check "$(date +%s)"
    if self_update interactive; then
        ui_info "$TOOL_NAME was updated to version $LATEST_TOOL_VERSION.\n\nThe new version is used from the next time you open it."
    fi
    maybe_update force
}

launch_flow() {
    if ! is_installed; then
        ui_question "Cricut Design Space isn't set up yet. Set it up now?" "Set up" "Cancel" && setup_flow
        exit 0
    fi
    # Opened again while it's already running (and maybe not visible)
    if [[ $# -eq 0 ]] && app_running; then
        local choice rc
        if have zenity; then
            choice="$(Z --question --width=480 --text="<b>Cricut Design Space is already running.</b>\n\nIf you can't see its window, restart it. If it still doesn't show up, try another graphics mode." \
                --ok-label="Restart it" --cancel-label="Show it" --extra-button="Graphics settings")"; rc=$?
            if (( rc == 0 )); then restart_app
            elif [[ "$choice" == "Graphics settings" ]]; then graphics_flow
            else run_app
            fi
        else
            ui_question "Cricut Design Space is already running. Restart it?" "Restart it" "Show it" && { restart_app; exit 0; }
            run_app
        fi
        exit 0
    fi
    # A fresh start checks for updates (at most once a day); sign-in links go straight through
    if [[ $# -eq 0 ]] && try_lock; then
        maybe_self_update
        maybe_update
        release_lock
    fi
    run_app "$@"
}

fix_login_flow() {
    is_installed || { ui_error "Cricut Design Space isn't set up yet."; return 1; }
    local link code
    link="$(ui_entry "Sign in to Cricut in your web browser first.\n\nThen copy the <b>whole address</b> from the browser (it contains <b>code=</b>, or starts with <b>cricut://</b>) and paste it here:")" || return 0
    link="$(printf '%s' "$link" | tr -d '[:space:]')"
    [[ -n "$link" ]] || return 0
    if [[ "$link" != cricut://* ]]; then
        code="$(printf '%s' "$link" | grep -o 'code=[^&#]*' | head -n1 | cut -d= -f2-)"
        [[ -n "$code" ]] || { ui_error "That address doesn't contain a sign-in code (code=…).\n\nTry signing in again and copy the address of the page you land on."; return 1; }
        link="cricut://?code=$code"
    fi
    log "Sign-in link pasted by hand"
    start_app_bg "$link"
    ui_info "Sent the sign-in to Cricut Design Space. It should now show you as signed in."
}

graphics_flow() {
    is_installed || { ui_error "Cricut Design Space isn't set up yet."; return 1; }
    local cur choice m modes items=("Test the graphics card options for me (recommended)")
    cur="$(graphics_mode)"
    mapfile -t modes < <(available_modes)
    for m in "${modes[@]}"; do items+=("$(graphics_label "$m")"); done
    choice="$(ui_list "Graphics mode — now using: $(graphics_label "$cur")\n\nSafe mode always works. The graphics card modes can make drawing smoother, but on some computers Cricut Design Space then doesn't show up." "${items[@]}")" || return 0
    [[ -n "$choice" ]] || return 0
    if [[ "$choice" == Test* ]]; then graphics_test_flow; return; fi
    for m in "${modes[@]}"; do
        [[ "$choice" == "$(graphics_label "$m")" ]] || continue
        state_set graphics_mode "$m"
        log "Graphics mode set to $m (chosen by hand)"
        if app_running; then
            ui_question "Restart Cricut Design Space now so the change takes effect?\n\nSave your project first." "Restart now" "Later" && restart_app
        else
            ui_question "Open Cricut Design Space now?" "Open it" "Not now" && start_app_bg
        fi
        return 0
    done
}

graphics_test_flow() {
    ui_question "<b>Find the best graphics mode</b>\n\nThis tries a few ways of letting Cricut Design Space use the graphics card, which makes drawing smoother.\n\nFor each one, Cricut Design Space opens and you tell me whether it looks right. It takes a couple of minutes.\n\n<b>Save your work first</b>: Design Space will be restarted a few times." \
        "Start" "Cancel" || return 0
    local modes=() mode i=0 n found="" fell_back=""
    mapfile -t modes < <(available_modes | grep -vx safe)
    n=${#modes[@]}
    local AAL_KEEP_DIALOGS=1 AAL_NO_APP_RAISE=1   # keep the questions above Design Space
    for mode in "${modes[@]}"; do
        i=$((i + 1))
        stop_app
        log "Graphics test: trying $mode"
        ( AAL_GRAPHICS_OVERRIDE="$mode"; release_lock; run_app ) </dev/null >/dev/null 2>&1 &
        sleep 4
        if ui_question "<b>Test $i of $n: $(graphics_label "$mode")</b>\n\nCricut Design Space is starting; give it 10–20 seconds.\n\nCan you see it, and does it look normal (not black, see-through or flickering)?" \
                "Yes, it looks good" "No"; then
            if app_log_shows_gpu_failure; then
                log "Graphics test: $mode showed a window, but the graphics card didn't start"
                fell_back="$mode"
                ui_info "It looks fine, but in this mode the graphics card didn't actually start (it quietly fell back to Safe mode). Trying the next one…"
                continue
            fi
            found="$mode"
            break
        fi
        log "Graphics test: $mode didn't work"
    done
    if [[ -n "$found" ]]; then
        state_set graphics_mode "$found"
        log "Graphics mode set to $found (by the test)"
        ui_info "Cricut Design Space will use <b>$(graphics_label "$found")</b> from now on. 🎉\n\nIf it ever doesn't show up, open $TOOL_NAME → Cricut Design Space → Graphics and choose Safe mode."
    else
        stop_app
        state_set graphics_mode safe
        log "Graphics test: nothing worked${fell_back:+ (graphics card never started)}; back to safe"
        start_app_bg
        ui_info "None of the graphics card options worked on this computer, so Cricut Design Space keeps using <b>Safe mode</b>. Everything still works; drawing may just be a little less smooth."
    fi
}

report_text() {
    detect_distro
    wine_env
    echo "== $TOOL_NAME $TOOL_VERSION help report — $(date) =="
    echo "System:          $DISTRO_NAME ($(uname -r))"
    echo "Desktop session: ${XDG_CURRENT_DESKTOP:-?} / ${XDG_SESSION_TYPE:-?}"
    echo "Wine (ours):     $(if [[ -x "$RUNTIME/bin/wine" ]]; then "$RUNTIME/bin/wine" --version 2>&1; else echo "not installed ($RUNTIME)"; fi)"
    echo "Wine (system):   $(PATH="$ORIG_PATH" wine --version 2>/dev/null || echo 'not installed')"
    echo "Wine in use:     $(command -v wine || echo none) — prefix last used with: $(state_get prefix_wine) from $(state_get prefix_wine_bin)"
    echo "zenity/kdialog:  $(have zenity && zenity --version 2>/dev/null || echo no) / $(have kdialog && echo yes || echo no)"
    echo "Prefix:          $PREFIX $([[ -f "$PREFIX/system.reg" ]] && echo '(exists)' || echo '(missing)')"
    echo "Design Space:    $(find_exe || true)"
    echo "Version:         $(installed_version)"
    echo "Running:         $(app_running && echo yes || echo no)"
    echo "Graphics mode:   $(graphics_mode) — $(graphics_label "$(graphics_mode)")"
    echo "GPU:             $(gpu_list | sed 's/^[^ ]* //' | tr '\n' ';')"
    echo "cricut:// opens: $(xdg-mime query default x-scheme-handler/cricut 2>/dev/null || echo '?')"
    echo "Serial group:    ${SERIAL_GROUP:-?}: db=$(in_group_db "${SERIAL_GROUP:-none}" && echo yes || echo no) session=$(in_group_session "${SERIAL_GROUP:-none}" && echo yes || echo no)"
    echo "Manager copy:    $INSTALLED_TOOL ($(tool_get tool_version))"
    echo
    echo "-- USB serial devices --"
    local d found=0
    for d in /dev/ttyUSB* /dev/ttyACM*; do
        [[ -e "$d" ]] || continue; found=1
        echo "$d  $(stat -c '%A %U %G' "$d")  readable+writable by me: $([[ -r "$d" && -w "$d" ]] && echo yes || echo NO)"
        getfacl -p "$d" 2>/dev/null | grep '^user:' | sed 's/^/    acl /'
    done
    (( found )) || echo "none"
    ls -l /dev/serial/by-id 2>/dev/null
    echo "Cricut ports:    $(cricut_ports | tr '\n' ' ')"
    echo "USB rule:        $UDEV_RULE: $(if [[ ! -f "$UDEV_RULE" ]]; then echo 'not installed'; elif [[ "$(cat "$UDEV_RULE")" == "$(udev_rule_text)" ]]; then echo 'current'; else echo 'OUTDATED'; fi)"
    echo "Bridge state:    keys=$(state_get usb_keys) coms=$(state_get usb_coms)"
    echo
    echo "-- Wine COM ports --"
    ls -l "$PREFIX"/dosdevices/com* 2>/dev/null || echo "none"
    echo
    echo "-- Wine registry: ports --"
    wine reg query 'HKLM\Software\Wine\Ports' 2>/dev/null | tr -d '\r'
    wine reg query 'HKLM\HARDWARE\DEVICEMAP\SERIALCOMM' 2>/dev/null | tr -d '\r'
    local k
    for k in $(state_get usb_keys | tr ';' ' '); do
        wine reg query "HKLM\\System\\CurrentControlSet\\Enum\\${k//\//\\}" /s 2>/dev/null | tr -d '\r'
    done
    echo
    echo "-- Serial port settings (raw mode shows -icanon -icrnl -ixon) --"
    local tty _
    while IFS='|' read -r tty _; do
        [[ -n "$tty" ]] && echo "$tty: $(stty -F "$DEVROOT/dev/$tty" -a 2>&1 | tr '\n' ' ' | grep -oE '(-?(icanon|icrnl|ixon|echo|opost|hupcl))( |$)' | tr -d '\n')"
    done < <(cricut_ports)
    echo
    echo "-- Design Space's helpers and the fixed Wine parts --"
    echo "Bundled:         $(if [[ -f "$HELPER_DLLS/x64/propsys.dll" ]]; then echo "$HELPER_DLLS"; else echo 'NO'; fi)"
    echo "Installed:       $(helper_dlls_ok && echo 'yes, current' || echo 'NO or outdated')"
    local exe; exe="$(find_exe)"
    while IFS= read -r exe; do
        echo "  $(dll_arch "$exe" || echo '?')  ${exe#"$PREFIX/drive_c/"}  propsys next to it: $([[ -f "$(dirname "$exe")/propsys.dll" ]] && echo yes || echo no)"
    done < <(helper_exes)
    wine reg query 'HKCU\Software\Wine\AppDefaults' /s 2>/dev/null | tr -d '\r' | grep -iE 'appdefaults|native' | head -n 20
    echo "Helper exits in the Design Space log:"
    grep -ahiE 'exit code|NativePlugin[A-Za-z]*Service' "$APP_LOG" "$APP_LOG.old" 2>/dev/null | tail -n 15 | cut -c1-240
    echo
    echo "-- USB devices --"
    lsusb 2>/dev/null || echo "lsusb not available"
    echo
    echo "-- State --"; cat "$STATE" 2>/dev/null
    echo
    echo "-- Last 150 lines of the manager log --"; tail -n 150 "$LOG" 2>/dev/null | clean_lines
    echo
    echo "-- Last 80 lines of the Design Space log --"; tail -n 80 "$APP_LOG" 2>/dev/null
    echo
    echo "-- Last 60 lines of the previous Design Space log --"; tail -n 60 "$APP_LOG.old" 2>/dev/null
}

report_flow() {
    local out; out="$(desktop_dir)"; [[ -d "$out" ]] || out="$HOME"
    out="$out/annoying-apps-help-report.txt"
    report_text 2>&1 | redact >"$out"
    ui_info "Saved a help report to:\n\n<b>$(esc "$out")</b>\n\nSend this file to whoever is helping you."
}

repair_flow() {   # runs in a subshell from the menu
    trap 'pui_close' EXIT
    take_lock
    ui_question "Repair downloads Cricut Design Space again and reinstalls it.\nYour designs are saved in your Cricut account and won't be lost.\n\nContinue?" \
        "Repair" "Cancel" || return 0
    local title="Repairing Cricut Design Space" steps=() s=0 need_root=0
    check_system || need_root=1
    if (( need_root )); then
        get_admin_rights "Some parts Cricut needs are missing and will be installed again." || return 0
        steps+=("Installing the parts Cricut needs")
    fi
    steps+=("Checking Wine, the Windows compatibility layer" "Downloading Cricut Design Space"
            "Checking the download" "Installing Cricut Design Space" "Updating the app menu")
    if (( need_root )); then install_system_parts "$title" "${steps[@]}"; s=1
    else pui_open "$title" "${steps[@]}"; fi
    app_running && stop_app
    pui_step "$s"
    [[ -x "$RUNTIME/bin/wine" ]] && ! "$RUNTIME/bin/wine" --version >/dev/null 2>&1 && rm -rf "${RUNTIME:?}"   # damaged: get it again
    install_runtime || fail "Couldn't download Wine (the Windows compatibility layer). Please check the internet connection."
    pui_run create_prefix || fail "Setting up Wine didn't work. Please save a help report."
    s=$((s + 1))
    local inst rc v
    inst="$(get_installer "$s")"; rc=$?
    if (( rc == 2 )); then pui_close; return 0; fi
    (( rc == 0 )) && [[ -n "$inst" ]] || fail "Couldn't download Cricut Design Space. Please check the internet connection."
    s=$((s + 2))
    pui_step "$s"
    run_installer "$inst" || fail "Reinstalling didn't work. Please save a help report."
    state_set helper_dlls ""
    pui_run install_helper_dlls
    v="$(installed_version)"; state_set installed_version "${v:-$LATEST_VERSION}"
    s=$((s + 1))
    pui_step "$s"
    integrate
    pui_done "Repair finished." "Cricut Design Space ${v:-} is installed again."
    notify "Cricut Design Space repaired" "It's ready to use."
    sleep 3
    pui_close
}

remove_cricut() {
    stop_app
    remove_wine_duplicates
    rm -f "${APP_DIR:?}/$CRICUT_DESKTOP" "$(desktop_dir)/$SHORTCUT_NAME"
    find "$XDG_DATA/icons" -type f -iname '*_cricut*design*space*' -delete 2>/dev/null
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    rm -rf "${CRICUT_HOME:?}"
}

uninstall_flow() {
    ui_question "Remove Cricut Design Space and its Windows environment?\n\n(Your designs are stored in your Cricut account.)" \
        "Remove" "Cancel" || return 0
    remove_cricut
    ui_info "Cricut Design Space has been removed."
    exit 10
}

menu_flow() {
    if ! is_installed; then setup_flow; return; fi
    # Running a newer copy of the manager replaces the installed one
    if [[ "$SELF" != "$INSTALLED_TOOL" ]]; then integrate; fi
    local v choice
    while true; do
        v="$(installed_version)"
        choice="$(ui_list "Cricut Design Space ${v:+version $v}" \
            "Open Cricut Design Space" \
            "Check for updates" \
            "Sign-in not working? Paste the link" \
            "Window not showing? Restart Design Space" \
            "Cricut not connecting over USB?" \
            "Graphics: $(graphics_label "$(graphics_mode)")" \
            "Repair (reinstall)" \
            "Save a help report to the Desktop" \
            "Uninstall")" || return 10
        case "$choice" in
            "Open Cricut Design Space")                 start_app_bg; return 0 ;;
            "Check for updates")                        check_all_updates ;;
            "Sign-in not working? Paste the link")      fix_login_flow ;;
            "Window not showing? Restart Design Space") restart_app; return 0 ;;
            "Cricut not connecting over USB?")          usb_flow ;;
            Graphics:*)                                 graphics_flow ;;
            "Repair (reinstall)")                       ( repair_flow ) ;;
            "Save a help report to the Desktop")        report_flow ;;
            "Uninstall")                                uninstall_flow ;;
            "")                                         return 10 ;;
        esac
    done
}

cricut_main() {
    local cmd="${1:-menu}"; [[ $# -gt 0 ]] && shift
    case "$cmd" in
        setup)       setup_flow ;;
        launch)      launch_flow "$@" ;;
        update)      if is_installed; then check_all_updates; else setup_flow; fi ;;
        fix-login)   fix_login_flow ;;
        graphics)    graphics_flow ;;
        usb)         usb_flow ;;
        menu)        menu_flow ;;
        repair)      ( repair_flow ) ;;
        report)      report_flow ;;
        report-text) report_text 2>&1 ;;
        uninstall)   uninstall_flow ;;
        remove)      remove_cricut ;;   # (without asking: part of removing the whole tool)
        adopt)       sed -i "s|^prefix_wine_bin=$1/|prefix_wine_bin=$CRICUT_HOME/|" "$STATE" 2>/dev/null   # moved from the old tool's folder
                     integrate ;;
        *)           ui_error "Unknown command: cricut $cmd"; return 2 ;;
    esac
}
