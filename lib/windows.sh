# shellcheck shell=bash disable=SC2034,SC2120,SC2119
# Installing, opening and removing any Windows program, each in its own Wine
# prefix. Loaded by annoying-apps.sh after core.sh; lib/fusion.sh adds the
# guided setup for Autodesk Fusion.

APPS="$DATA/apps"               # one folder per program: apps/ID/{prefix,app.conf,programs,icons,app.log}
DOWNLOADS="$DATA/downloads"

# ----------------------------------------------------------------------------
# System packages: the one step that needs administrator rights
# ----------------------------------------------------------------------------
NEEDED_PKGS=()
check_system() {   # fills NEEDED_PKGS; returns 0 if nothing needs installing
    detect_distro
    NEEDED_PKGS=()
    # The distribution's Wine isn't what runs the programs, but it brings the libraries ours uses
    have wine       || NEEDED_PKGS+=(wine)
    have zenity     || NEEDED_PKGS+=(zenity)
    have curl       || NEEDED_PKGS+=(curl)
    have cabextract || NEEDED_PKGS+=(cabextract)
    have unzip      || NEEDED_PKGS+=(unzip)
    have python3    || NEEDED_PKGS+=("$([[ "$PKG" == pacman ]] && echo python || echo python3)")
    have xdg-mime   || NEEDED_PKGS+=(xdg-utils)
    have update-desktop-database || NEEDED_PKGS+=(desktop-file-utils)
    (( ${#NEEDED_PKGS[@]} == 0 ))
}

# Installs packages. Runs as root; nothing else does.
ROOT_SCRIPT='
set -e
pkg="$1"; marker="$2"; shift 2
# Tell the caller that the password was accepted (used with pkexec)
[ -n "$marker" ] && : > "$marker" 2>/dev/null || true
case "$pkg" in
  dnf)    dnf install -y "$@" ;;
  pacman) pacman -S --needed --noconfirm "$@" ;;
  *)      echo "No supported package manager" >&2; exit 3 ;;
esac
'

root_run() {   # root_run MARKER  (runs ROOT_SCRIPT as root the chosen way)
    local args=("$PKG" "${1:-}" "${NEEDED_PKGS[@]}")
    case "$ROOT_METHOD" in
        sudo-nopass) sudo -n /bin/bash -c "$ROOT_SCRIPT" aal-root "${args[@]}" ;;
        sudo)        printf '%s\n' "$ROOT_PW" | sudo -S -k -p '' /bin/bash -c "$ROOT_SCRIPT" aal-root "${args[@]}" ;;
        pkexec)      pkexec /bin/bash -c "$ROOT_SCRIPT" aal-root "${args[@]}" ;;
        *)           echo "No way to get administrator rights" >&2; return 1 ;;
    esac
}

# One time per computer: the packages everything else needs. Returns 1 if the person cancels.
need_system_parts() {
    check_system && return 0
    log "Missing packages: ${NEEDED_PKGS[*]} (on $DISTRO_NAME)"
    if [[ -z "$PKG" ]]; then
        ui_error "This tool can install what it needs on Fedora, Nobara, CachyOS and similar systems, but not on $(esc "$DISTRO_NAME").\n\nPlease install these yourself, then try again:\n\n<tt>${NEEDED_PKGS[*]}</tt>"
        return 1
    fi
    get_admin_rights "<b>One-time setup</b>\n\nThis computer needs a few parts to run Windows programs: ${NEEDED_PKGS[*]}." "Install" || return 1
    local rc mdir pid
    if [[ "$ROOT_METHOD" == pkexec ]]; then   # the system's own password window first, alone on screen
        mdir="$(mktemp -d)"
        raise_class_bg polkit 90
        root_run "$mdir/ok" >>"$LOG" 2>&1 &
        pid=$!
        while kill -0 "$pid" 2>/dev/null && [[ ! -e "$mdir/ok" ]]; do sleep 0.3; done
        pui_open "One-time setup" "Installing the parts Windows programs need"
        wait "$pid"; rc=$?
        rm -rf "${mdir:?}"
    else
        pui_open "One-time setup" "Installing the parts Windows programs need"
        [[ -n "$PUI_DIR" ]] || notify "One-time setup" "Installing a few parts. This can take some minutes; a window appears when it's done."
        root_run "" >>"$LOG" 2>&1; rc=$?
    fi
    ROOT_PW=""
    log "System parts RC=$rc"
    pui_close
    hash -r
    if (( rc != 0 )) || ! check_system; then
        ui_error "Installing the parts didn't finish. Is the internet connected?\n\nPlease try again, or save a help report."
        return 1
    fi
    return 0
}

# ----------------------------------------------------------------------------
# Wine
#
# Programs run on this tool's own copy of Wine: a portable build (Kron4ek/
# Wine-Builds), the same on every computer and not changed by system updates.
# In it, the X11 window driver is replaced by the same version with a small
# patch (patches/, wine-parts/winex11.so) that Autodesk Fusion needs: without
# it, Fusion's panels float on top of every other window. A second patched
# file, ntdll.dll, can hide from a program that it runs on Wine. Neither does
# anything unless a program's settings turn it on.
#
# Each program remembers the Wine version it was installed with and keeps it,
# so a new version here never changes a program that already works.
# ----------------------------------------------------------------------------
WINE_VERSION="12.0-rc2"
WINE_URL="https://github.com/Kron4ek/Wine-Builds/releases/download/$WINE_VERSION/wine-$WINE_VERSION-amd64-wow64.tar.xz"
WINE_SHA256="f4b0b25f0814bbef17e272bca8bb689629540927802cfaef94675b9395233421"
MONO_VERSION="11.3.0"          # the one this Wine version asks for (.NET programs)
MONO_URL="https://github.com/wine-mono/wine-mono/releases/download/wine-mono-$MONO_VERSION/wine-mono-$MONO_VERSION-x86.msi"
MONO_SHA256="df2dfc1665c2511882e7cabd56eafd0c0a3d94e5a7e86f969277f6c189d418d3"
DXVK_VERSION="3.2.1"           # Direct3D through Vulkan
DXVK_URL="https://github.com/doitsujin/dxvk/releases/download/v$DXVK_VERSION/dxvk-$DXVK_VERSION.tar.gz"
DXVK_SHA256="18798917339c189a6b310f7f72a52fb85bbffc3b2c947b7934b5d271e522405c"
TRICKS_VERSION="20260125"      # winetricks: installs Microsoft's runtimes
TRICKS_URL="https://raw.githubusercontent.com/Winetricks/winetricks/b76e1ee79ac57d7aceb384f74518fc423265810c/src/winetricks"
TRICKS_SHA256="431f82fc74000e6c864409f1d8fb495d696c03928808e3e8acffc45179312a7b"
# (the test suite uses its own small files instead of these downloads)
# shellcheck disable=SC1090
[[ -n "${AAL_TEST_PINS:-}" ]] && . "$AAL_TEST_PINS"

RUNTIMES="$DATA/wine"
RUNTIME="$RUNTIMES/$WINE_VERSION"
WINE_PARTS="${AAL_WINE_PARTS:-$HERE/wine-parts}"
[[ -d "$WINE_PARTS" || -n "${AAL_WINE_PARTS:-}" ]] || WINE_PARTS="$HERE/build/wine-parts"   # (a git checkout, after ./build-wine-parts.sh)

runtime_installed() { [[ -x "$RUNTIME/bin/wine" ]]; }

# Our patched files in place of the same files of the portable build (kept as *.original).
# Also run before Fusion starts, so an update of this tool reaches a Wine that's already there.
install_wine_parts() {   # install_wine_parts WINE_FOLDER
    local part to dest
    for part in winex11.so:x86_64-unix ntdll.dll:x86_64-windows; do
        to="${part##*:}"; part="${part%%:*}"; dest="$1/lib/wine/$to/$part"
        [[ -f "$WINE_PARTS/$part" && -f "$dest" && ! -e "$dest.unsuitable" ]] || continue
        cmp -s "$WINE_PARTS/$part" "$dest" && continue
        [[ -f "$dest.original" ]] || cp -p "$dest" "$dest.original" || continue
        cp "$WINE_PARTS/$part" "$dest.new" && mv -f "$dest.new" "$dest"
        if [[ "$part" == *.so ]] && LC_ALL=C ldd "$dest" 2>&1 | grep -q 'GLIBC.* not found'; then   # a system older than it was built for
            wine_part_back "$dest"
        fi
    done
}
wine_part_back() {   # wine_part_back FILE  -> Wine's own file again, for good
    [[ -f "$1.original" ]] || return 1
    log "The patched ${1##*/} doesn't work on this system; using Wine's own"
    mv -f "$1.original" "$1"; : >"$1.unsuitable"
}

install_runtime() {   # about 180 MB, once (progress in the progress window)
    runtime_installed && return 0
    local tar="$DOWNLOADS/${WINE_URL##*/}" mono="$DOWNLOADS/${MONO_URL##*/}" tmp
    mkdir -p "$DOWNLOADS" "$RUNTIMES"
    fetch "$WINE_URL" "$tar" "$WINE_SHA256" || return 1
    fetch "$MONO_URL" "$mono" "$MONO_SHA256" || log "Wine Mono (.NET) couldn't be downloaded; continuing without it"
    pui_status "Unpacking"
    tmp="$(mktemp -d "$RUNTIMES/.unpack.XXXXXX")" || return 1
    if ! tar -xJf "$tar" -C "$tmp" --strip-components=1 2>>"$LOG" || [[ ! -x "$tmp/bin/wine" ]]; then
        log "Couldn't unpack Wine"; rm -rf "${tmp:?}"; return 1
    fi
    if [[ -f "$mono" ]]; then mkdir -p "$tmp/share/wine/mono" && mv -f "$mono" "$tmp/share/wine/mono/"; fi
    install_wine_parts "$tmp"
    chmod 755 "$tmp"
    rm -rf "${RUNTIME:?}" && mv "$tmp" "$RUNTIME" || return 1
    rm -f "$tar"
    remove_old_runtimes
    log "Installed Wine $WINE_VERSION in $RUNTIME"
    return 0
}

remove_old_runtimes() {   # Wine versions no program uses any more, unfinished unpacking
    local d used
    used="$(cat "$APPS"/*/app.conf 2>/dev/null | sed -n 's/^wine=//p')"
    for d in "$RUNTIMES"/* "$RUNTIMES"/.unpack.*; do
        [[ -d "$d" && "$d" != "$RUNTIME" ]] || continue
        grep -qxF "${d##*/}" <<<"$used" || rm -rf "$d"
    done
}

# ----------------------------------------------------------------------------
# Programs: each has its own folder and Wine prefix
# ----------------------------------------------------------------------------
APP_ID=""; APP=""; PREFIX=""; APP_LOG=""; APP_NAME=""

app_select() {   # app_select ID  (the functions below work on the selected program)
    [[ "$1" =~ ^[a-z0-9][a-z0-9-]{0,59}$ && -d "$APPS/$1" ]] || return 1
    APP_ID="$1"; APP="$APPS/$1"; PREFIX="$APP/prefix"; APP_LOG="$APP/app.log"
    APP_NAME="$(conf_get name)"; APP_NAME="${APP_NAME:-$1}"
}
conf_get() { local STATE="$APP/app.conf"; state_get "$1"; }
conf_set() { local STATE="$APP/app.conf"; state_set "$1" "$2"; }

app_ids() { local d; for d in "$APPS"/*/; do d="${d%/}"; [[ -f "$d/app.conf" ]] && printf '%s\n' "${d##*/}"; done; }
app_name_of() { local STATE="$APPS/$1/app.conf"; state_get name; }

slug() {   # "Foo Bar 2" -> foo-bar-2
    local s; s="$(printf '%s' "$1" | iconv -f utf-8 -t ascii//TRANSLIT 2>/dev/null | tr 'A-Z' 'a-z' | tr -cs 'a-z0-9' '-' | sed 's/^-*//; s/-*$//' | cut -c1-40 | sed 's/-*$//')"
    printf '%s' "${s:-program}"
}

app_new() {   # app_new NAME [RECIPE]  -> creates and selects it
    local base id n=2
    base="$(slug "$1")"; id="$base"
    while [[ -e "$APPS/$id" ]]; do id="$base-$n"; n=$((n + 1)); done
    mkdir -p "$APPS/$id" || return 1
    : >"$APPS/$id/app.conf"
    app_select "$id"
    conf_set name "$1"; APP_NAME="$1"
    conf_set status installing
    conf_set wine "$WINE_VERSION"
    [[ -n "${2:-}" ]] && conf_set recipe "$2"
    log "New program: $1 ($id)"
}

app_delete() {   # deletes the selected program completely
    [[ -n "$APP_ID" && "$APP" == "$APPS/$APP_ID" && -d "$APP" ]] || return 1
    stop_app
    rm -f "${APP_DIR:?}/wam-$APP_ID."*.desktop
    rm -f "$(desktop_dir)/wam-$APP_ID."*.desktop
    rm -rf "${APP:?}"
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    remove_old_runtimes
    log "Removed: $APP_NAME ($APP_ID)"
}

wine_env() {
    local rt; rt="$RUNTIMES/$(conf_get wine)"
    [[ -x "$rt/bin/wine" ]] || rt="$RUNTIME"
    export PATH="$ORIG_PATH"
    [[ -x "$rt/bin/wine" ]] && export PATH="$rt/bin:$ORIG_PATH"
    export WINEPREFIX="$PREFIX" WINEARCH=win64
    export WINEDEBUG="${WINEDEBUG:-fixme-all}"
    export WINEDLLOVERRIDES="winemenubuilder.exe=d"   # we make the menu entries
    export DXVK_LOG_PATH=none DXVK_LOG_LEVEL="${DXVK_LOG_LEVEL:-warn}"
    unset ELECTRON_RUN_AS_NODE WINELOADER WINESERVER WINEDLLPATH
}

win_path() { printf 'Z:%s' "${1//\//\\}"; }                        # /home/me/x.exe -> Z:\home\me\x.exe
app_procs() { [[ -d "$PREFIX" ]] && py procs "$PREFIX" "$@" 2>/dev/null; }   # programs running in it: PID name
app_running() { [[ -n "$(app_procs)" ]]; }

stop_app() {   # ends everything running in the selected program's prefix
    [[ -d "$PREFIX" && -n "$(app_procs all)" ]] || return 0
    log "Stopping: $APP_NAME"
    : >"$APP/.stopped"
    ( wine_env; wineserver -k; timeout 15 wineserver -w ) >>"$LOG" 2>&1
    local pid _
    while IFS=$'\t' read -r pid _; do [[ -n "$pid" ]] && kill -9 "$pid" 2>/dev/null; done < <(app_procs all)
    return 0
}

create_prefix() {
    wine_env
    mkdir -p "$PREFIX"
    local off="mshtml="                                             # (no install question for the web page part now;
    compgen -G "$RUNTIME/share/wine/mono/*.msi" >/dev/null || off+=";mscoree="   # Wine asks when a program needs it)
    [[ "${1:-}" == no-mono ]] && off="mshtml=;mscoree="
    WINEDLLOVERRIDES="$WINEDLLOVERRIDES;$off" wine wineboot --init || return 1
    wineserver -w
    [[ -f "$PREFIX/system.reg" ]] || return 1
    local reg="$APP/setup.reg" desk="$PREFIX/drive_c/users/$USER/Desktop"
    # Windows programs shouldn't add menu entries or become the default for file types behind our back
    cat >"$reg" <<'EOF'
REGEDIT4

[HKEY_CURRENT_USER\Software\Wine\DllOverrides]
"winemenubuilder.exe"=""

[HKEY_CURRENT_USER\Software\Wine\FileOpenAssociations]
"Enable"="N"

EOF
    wine reg import "$(win_path "$reg")" || return 1
    rm -f "$reg"
    # Desktop icons that installers make stay inside (Documents, Downloads and so on are your real folders)
    if [[ -L "$desk" ]]; then rm -f "$desk" && mkdir -p "$desk"; fi
    wineserver -w
    conf_set prefix_wine "$(wine --version 2>/dev/null)"
    return 0
}

prefix_current() {   # does the prefix fit the Wine version it runs on?
    ( wine_env; [[ "$(conf_get prefix_wine)" == "$(wine --version 2>/dev/null)" ]] )
}

update_prefix() {
    wine_env
    log "Updating $APP_NAME's Windows environment from $(conf_get prefix_wine) to $(wine --version)"
    WINEDLLOVERRIDES="$WINEDLLOVERRIDES;mshtml=" wine wineboot -u && wineserver -w || return 1
    [[ "$(conf_get dxvk)" == on ]] && dxvk_on
    conf_set prefix_wine "$(wine --version 2>/dev/null)"
}

# --- Direct3D through Vulkan (DXVK) ------------------------------------------
DXVK_DLLS=(d3d8 d3d9 d3d10core d3d11 dxgi)

dxvk_reg() {   # dxvk_reg native|remove
    local d v
    printf 'REGEDIT4\n\n[HKEY_CURRENT_USER\\Software\\Wine\\DllOverrides]\n'
    for d in "${DXVK_DLLS[@]}"; do
        if [[ "$1" == remove ]]; then v="-"; else v='"native,builtin"'; fi
        printf '"*%s"=%s\n' "$d" "$v"
    done
    printf '\n'
}

dxvk_on() {
    local tar="$DOWNLOADS/dxvk-$DXVK_VERSION.tar.gz" tmp d reg="$APP/dxvk.reg"
    wine_env
    fetch "$DXVK_URL" "$tar" "$DXVK_SHA256" || return 1
    tmp="$(mktemp -d)" || return 1
    tar -xzf "$tar" -C "$tmp" --strip-components=1 || { rm -rf "${tmp:?}"; return 1; }
    for d in "${DXVK_DLLS[@]}"; do
        cp -f --remove-destination "$tmp/x64/$d.dll" "$PREFIX/drive_c/windows/system32/$d.dll" || { rm -rf "${tmp:?}"; return 1; }
        cp -f --remove-destination "$tmp/x32/$d.dll" "$PREFIX/drive_c/windows/syswow64/$d.dll" || { rm -rf "${tmp:?}"; return 1; }
    done
    rm -rf "${tmp:?}"
    dxvk_reg native >"$reg"
    wine reg import "$(win_path "$reg")" || return 1
    rm -f "$reg"
    conf_set dxvk on
}

dxvk_off() {
    local d reg="$APP/dxvk.reg" rt
    wine_env
    dxvk_reg remove >"$reg"
    wine reg import "$(win_path "$reg")" || return 1
    rm -f "$reg"
    rt="$(dirname "$(dirname "$(command -v wine)")")/lib/wine"
    for d in "${DXVK_DLLS[@]}"; do
        rm -f "$PREFIX/drive_c/windows/system32/$d.dll" "$PREFIX/drive_c/windows/syswow64/$d.dll"
        [[ -f "$rt/x86_64-windows/$d.dll" ]] && cp "$rt/x86_64-windows/$d.dll" "$PREFIX/drive_c/windows/system32/"   # (Wine has no 64-bit d3d8)
        [[ -f "$rt/i386-windows/$d.dll" ]] && cp "$rt/i386-windows/$d.dll" "$PREFIX/drive_c/windows/syswow64/"
    done
    conf_set dxvk off
}

# --- which graphics card ------------------------------------------------------
nvidia_hybrid() {   # a laptop with NVIDIA next to built-in graphics, and NVIDIA's own driver running
    [[ -e "${AAL_NVIDIA_PROC:-/proc/driver/nvidia/version}" ]] || return 1
    local l; l="$(gpu_list)"
    grep -qi nvidia <<<"$l" && grep -qvi nvidia <<<"$l"
}

gpu_env() {
    [[ "$(conf_get gpu)" == nvidia ]] && nvidia_hybrid || return 0
    export __NV_PRIME_RENDER_OFFLOAD=1 __GLX_VENDOR_LIBRARY_NAME=nvidia __VK_LAYER_NV_optimus=NVIDIA_only
}

# --- Microsoft's runtimes, through winetricks ----------------------------------
tricks() {   # tricks VERB...  (output to the program's log)
    local t="$DOWNLOADS/winetricks-$TRICKS_VERSION"
    fetch "$TRICKS_URL" "$t" "$TRICKS_SHA256" || return 1
    wine_env
    log "winetricks $*"
    WINE="$(command -v wine)" WINESERVER="$(command -v wineserver)" WINETRICKS_LATEST_VERSION_CHECK=disabled \
        W_CACHE="$DOWNLOADS/winetricks" bash "$t" -q "$@" </dev/null >>"$APP_LOG" 2>&1
    local rc=$?
    log "winetricks $* RC=$rc"
    return "$rc"
}

# ----------------------------------------------------------------------------
# A program's entries: what it can start, menu entries, icons, links
#
# apps/ID/programs has one line per entry, tab separated:
#   KEY  NAME  EXE (path)  ARGUMENTS (as Windows has them)  FOLDER  ICON
# ----------------------------------------------------------------------------
prog_list() { cat "$APP/programs" 2>/dev/null; }
prog_row()  { awk -F'\t' -v k="$1" '$1 == k {print; exit}' "$APP/programs" 2>/dev/null; }

# A tab-separated line into variables; keeps empty fields (plain "read" would swallow them)
read_row() { IFS=$'\x1f' read -r P_KEY P_NAME P_EXE P_ARGS P_FOLDER _ <<<"${1//$'\t'/$'\x1f'}"; }
P_KEY=""; P_NAME=""; P_EXE=""; P_ARGS=""; P_FOLDER=""

prog_set() {   # reads "name exe args folder icon" lines (from winfiles.py programs) and makes them the program's entries
    local tmp="$APP/.programs.tmp" name exe args folder icon key base n used=" "
    mkdir -p "$APP/icons"
    : >"$tmp"
    while IFS=$'\x1f' read -r name exe args folder icon; do
        [[ -n "$exe" ]] || continue
        base="$(slug "$name")"; key="$base"; n=2
        while [[ "$used" == *" $key "* ]]; do key="$base-$n"; n=$((n + 1)); done
        used+="$key "
        py icon "$icon" "$APP/icons/$key.png" 2>>"$LOG" || py icon "$exe,0" "$APP/icons/$key.png" 2>/dev/null || rm -f "$APP/icons/$key.png"
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$key" "$name" "$exe" "$args" "$folder" "$icon" >>"$tmp"
    done < <(tr '\t' '\037')
    mv -f "$tmp" "$APP/programs"
    write_app_entries
}

# Menu entries for all of the selected program's entries. They keep the names
# they had in Windows App Manager ("wam-"), so pinned icons keep working.
write_app_entries() {
    local row icon file cls
    mkdir -p "$APP_DIR"
    rm -f "${APP_DIR:?}/wam-$APP_ID."*.desktop
    while IFS= read -r row; do
        [[ -n "$row" ]] || continue
        read_row "$row"
        icon="application-x-executable"; [[ -s "$APP/icons/$P_KEY.png" ]] && icon="$APP/icons/$P_KEY.png"
        file="$APP_DIR/wam-$APP_ID.$P_KEY.desktop"
        cls="$(basename "$P_EXE")"
        cat >"$file" <<EOF
[Desktop Entry]
Type=Application
Name=$(one_line "$P_NAME")
Comment=Windows program, installed with $TOOL_NAME
Exec=$(desktop_quote "$INSTALLED_TOOL") launch $APP_ID $P_KEY
Icon=$icon
Terminal=false
Categories=$(if [[ "$(conf_get recipe)" == fusion ]]; then echo "Graphics;Engineering;"; else echo "Utility;"; fi)
StartupWMClass=${cls,,}
StartupNotify=true
Actions=settings;uninstall;

[Desktop Action settings]
Name=Settings and help
Exec=$(desktop_quote "$INSTALLED_TOOL") settings $APP_ID

[Desktop Action uninstall]
Name=Uninstall
Exec=$(desktop_quote "$INSTALLED_TOOL") uninstall $APP_ID
EOF
    done < <(prog_list)
    register_links
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    return 0
}

# Link types the program registered (foo://...), so the browser can hand a
# sign-in back to it. Types that already open something on this computer keep it.
register_links() {
    local s types="" ours="wam-$APP_ID.links.desktop" now
    while IFS= read -r s; do
        [[ "$s" =~ ^[a-z][a-z0-9+.-]+$ ]] || continue
        now="$(xdg-mime query default "x-scheme-handler/$s" 2>/dev/null)"
        if [[ -n "$now" && "$now" != "$ours" ]] && { [[ -f "$APP_DIR/$now" ]] || compgen -G "/usr/share/applications/$now" >/dev/null || compgen -G "/var/lib/flatpak/exports/share/applications/$now" >/dev/null; }; then
            [[ "$(conf_get recipe)" == fusion && "$s" == adskidmgr ]] || { log "Links $s:// already open with $now"; continue; }
        fi
        types+="x-scheme-handler/$s;"
    done < <({ py schemes "$PREFIX" 2>/dev/null; [[ "$(conf_get recipe)" == fusion ]] && echo adskidmgr; } | sort -u)
    [[ "$types" == "$(conf_get links)" && -f "$APP_DIR/$ours" ]] && return 0
    conf_set links "$types"
    if [[ -z "$types" ]]; then rm -f "${APP_DIR:?}/$ours"; return 0; fi
    cat >"$APP_DIR/$ours" <<EOF
[Desktop Entry]
Type=Application
Name=$(one_line "$APP_NAME") (links)
Exec=$(desktop_quote "$INSTALLED_TOOL") open-url $APP_ID %u
NoDisplay=true
Terminal=false
MimeType=$types
EOF
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    while IFS= read -r s; do [[ -n "$s" ]] && xdg-mime default "$ours" "$s" 2>/dev/null; done < <(tr ';' '\n' <<<"$types")
    log "Links for $APP_NAME: $types"
}

# Lets the person choose which of the found programs get a menu entry.
choose_programs() {   # choose_programs FOUND_LINES -> 0 if at least one entry was made
    local found="$1" n line items=() names chosen="" known
    n="$(grep -c . <<<"$found")"
    (( n > 0 )) || return 1
    if (( n == 1 )); then prog_set <<<"$found"; return 0; fi
    known="$(cut -f3,4 "$APP/programs" 2>/dev/null)"
    local i=0
    while IFS= read -r line; do
        i=$((i + 1))
        if [[ -n "$known" ]]; then grep -qxF "$(cut -f2,3 <<<"$line")" <<<"$known" && items+=("+$i. $(cut -f1 <<<"$line")") || items+=("-$i. $(cut -f1 <<<"$line")")
        else items+=("+$i. $(cut -f1 <<<"$line")"); fi
    done <<<"$found"
    names="$(ui_check "<b>$(esc "$APP_NAME") has several programs.</b>\n\nWhich ones do you want in your app menu?" "${items[@]}")" || { [[ -n "$known" ]] && return 0; names="$(printf '%s\n' "${items[@]#?}")"; }
    [[ -n "$names" ]] || { [[ -n "$known" ]] && return 0; names="${items[0]#?}"; }
    while IFS= read -r line; do
        [[ "$line" =~ ^([0-9]+)\. ]] && chosen+="$(sed -n "${BASH_REMATCH[1]}p" <<<"$found")"$'\n'
    done <<<"$names"
    prog_set <<<"$chosen"
}

# ----------------------------------------------------------------------------
# Installing any Windows program
# ----------------------------------------------------------------------------
IN_KIND=""; IN_NAME=""; IN_INSTALLER=""; IN_RECIPE=""; IN_ARCH=""
inspect_file() {   # fills IN_* from a file
    local out; out="$(py info "$1" 2>>"$LOG")" || return 1
    IN_KIND="$(sed -n 's/^kind=//p' <<<"$out")";           IN_NAME="$(sed -n 's/^name=//p' <<<"$out")"
    IN_INSTALLER="$(sed -n 's/^installer=//p' <<<"$out")"; IN_RECIPE="$(sed -n 's/^recipe=//p' <<<"$out")"
    IN_ARCH="$(sed -n 's/^arch=//p' <<<"$out")"
    log "File: $(tr '\n' ' ' <<<"$out")"
}

ensure_runtime() {   # inside a progress window step
    install_runtime || fail "Couldn't download Wine, which runs Windows programs. Is the internet connected?\n\nPlease try again."
}

# Runs an installer in the selected prefix, in its own window, and waits until it's really finished.
run_installer() {   # run_installer FILE  -> the installer's exit code
    local file="$1" cmd rc cls names asked=0 last="" since
    case "${file,,}" in
        *.msi) cmd=(msiexec /i "$(win_path "$file")"); cls="msiexec.exe" ;;
        *)     cmd=("$file"); cls="$(basename "$file")" ;;
    esac
    log "Running the installer: $(basename "$file")"
    raise_class_bg "${cls,,}" 90
    ( release_lock; wine_env; gpu_env; cd "$(dirname "$file")" || exit 1; exec wine "${cmd[@]}" ) </dev/null >>"$APP_LOG" 2>&1
    rc=$?
    log "Installer exit code: $rc"
    # Many installers hand over to a second program, or start the new program at the end
    sleep 2
    since="$(date +%s)"
    while names="$(app_procs | cut -f2 | sort -u)"; [[ -n "$names" ]]; do
        if [[ "$names" != "$last" ]]; then last="$names"; since="$(date +%s)"; fi
        pui_status "Still open: $(tr '\n' ' ' <<<"$names" | cut -c1-70)"
        if (( $(date +%s) - since >= (asked ? 90 : 12) )); then
            if ui_question "<b>Is the installer finished?</b>\n\nThis is still open: $(esc "$(paste -sd, <<<"$names" | sed 's/,/, /g')")\n\nIf $(esc "$APP_NAME") itself has opened already, the installer is finished: choose <b>It's finished</b>. It keeps running." \
                    "It's finished" "Not yet"; then break; fi
            asked=1; since="$(date +%s)"
        fi
        sleep 1
    done
    pui_status ""
    # Wine saves the registry when it winds down; the link types are read from there
    app_running || ( wine_env; timeout 30 wineserver -w )
    return "$rc"
}

find_programs() { py programs "$PREFIX" "${1:-0}" 2>>"$LOG"; }

finish_app() {   # the program is installed: remember it, offer to open it
    conf_set status ready
    conf_set installed "$(date +%F)"
    integrate_tool
    pui_close
    release_lock
    local row; row="$(prog_list | head -n1)"
    read_row "$row"
    if app_running; then
        ui_info "<b>$(esc "$APP_NAME") is installed.</b>\n\nYou'll find it in your app menu. To change its settings or remove it, open <b>$TOOL_NAME</b>."
    elif ui_question "<b>$(esc "$APP_NAME") is installed.</b>\n\nYou'll find it in your app menu. To change its settings or remove it, open <b>$TOOL_NAME</b>.\n\nOpen it now?" "Open it" "Close"; then
        launch_app "$APP_ID" "$P_KEY"
    fi
    return 0
}

portable_dir() { printf '%s/drive_c/Program Files/%s' "$PREFIX" "$(tr -d '\\/:*?"<>|' <<<"$APP_NAME")"; }

copy_portable() {   # copy_portable FILE  (a program without an installer: put it on the prefix's C: drive)
    local dir src from size; dir="$(portable_dir)"
    src="$(dirname "$1")"; mkdir -p "$dir" || return 1
    from="$(readlink -f "$src")"
    # A program with its own folder of files needs all of them; one lying around in Downloads doesn't
    if [[ "$from" != "$(readlink -f "$HOME")" && "$from" != "$(xdg-user-dir DOWNLOAD 2>/dev/null)" && "$from" != "$(desktop_dir)" ]] \
            && compgen -G "$src/*.[dD][lL][lL]" >/dev/null; then
        size="$(du -sm "$src" 2>/dev/null | cut -f1)"
        log "Copying the whole folder ($size MB)"
        cp -r "$src/." "$dir/"
    else
        cp "$1" "$dir/"
    fi
}

install_flow() {   # install_flow [FILE]
    local file="${1:-}" name existing="" id kind_portable=0 since rc found title choice s
    need_system_parts || return 0
    if [[ -z "$file" ]]; then file="$(ui_file "Choose the Windows installer")" || return 0; fi
    [[ "$file" == file://* ]] && file="$(python3 -I -c 'import sys,urllib.parse as u; print(u.unquote(u.urlparse(sys.argv[1]).path))' "$file")"
    file="$(readlink -f "$file")"
    [[ -f "$file" ]] || { ui_error "Couldn't find that file."; return 1; }
    if ! inspect_file "$file"; then ui_error "Couldn't read that file."; return 1; fi

    case "$IN_KIND" in
        exe|msi|zip) ;;
        msix) ui_error "This is a Microsoft Store package (.msix or .appx). Wine can't install those.\n\nLook for an <b>.exe</b> or <b>.msi</b> download on the maker's website."; return 1 ;;
        *)    ui_error "<b>$(esc "$(basename "$file")")</b> isn't a Windows program or installer.\n\nChoose an .exe, .msi or .zip file."; return 1 ;;
    esac
    if [[ "$IN_ARCH" == arm64 ]]; then
        ui_error "This download is for Windows on ARM computers. Please get the 64-bit (x64) version instead."; return 1
    fi
    if [[ "$IN_RECIPE" == fusion ]]; then
        ui_question "<b>This is Autodesk Fusion.</b>\n\nFusion doesn't work with a normal install: it needs special parts and settings. The guided setup takes care of that and downloads the right installer from Autodesk itself." \
            "Use the guided setup" "Cancel" && fusion_flow
        return
    fi
    if [[ "$IN_RECIPE" == cricut ]]; then
        if cricut_installed; then
            ui_question "<b>Cricut Design Space is already installed.</b>\n\nIt updates itself: there's no need to install a new version by hand." "Open its page" "Close" && run_cricut menu
        elif ui_question "<b>This is Cricut Design Space.</b>\n\nIt needs special parts, for example for the USB cable. The guided setup takes care of that and downloads the newest version from Cricut itself." \
            "Use the guided setup" "Cancel"; then run_cricut setup; fi
        return
    fi
    if [[ "$IN_KIND" == exe && -z "$IN_INSTALLER" ]]; then
        ui_question "Is <b>$(esc "$(basename "$file")")</b> an installer, or the program itself?\n\nIt doesn't look like an installer." "The program itself" "An installer" && kind_portable=1
    fi

    # The same program again: an update of it, or a separate copy?
    for id in $(app_ids); do
        if [[ "$(app_name_of "$id")" == "$IN_NAME" ]]; then existing="$id"; break; fi
    done
    if [[ -n "$existing" ]]; then
        choice="$(ui_list "<b>$(esc "$IN_NAME") is already installed.</b>" "Update it (install over it)" "Install a separate copy")" || return 0
        [[ "$choice" == Update* ]] || existing=""
    fi
    if [[ -z "$existing" ]]; then
        name="$(ui_entry "Install a Windows program: $(basename "$file" | tr -d '\\')\n\nIt gets its own separate Windows environment, so it can't get in the way of other programs, and uninstalling removes all of it.\nOnly install programs you trust: like on Windows, they can open your files.\n\nName:" "$IN_NAME" "Install")" || return 0
        name="$(one_line "$name" | tr -d '|' | sed 's/^ *//; s/ *$//' | cut -c1-60)"
        [[ -n "$name" ]] || name="${IN_NAME:-Windows program}"
    fi

    take_lock
    mkdir -p "$APPS"
    if [[ -n "$existing" ]]; then
        app_select "$existing"
        app_running && { ui_question "<b>$(esc "$APP_NAME") is open.</b>\n\nIt has to close first. Save your work." "Close it" "Cancel" || return 0; stop_app; }
    else
        app_new "$name" || { ui_error "Couldn't create a folder for it. Is the disk full?"; return 1; }
    fi
    title="Installing $APP_NAME"
    s=0
    local steps=()
    runtime_installed || steps+=("Downloading Wine, which runs Windows programs (one time, about 180 MB)")
    [[ -z "$existing" ]] && steps+=("Creating its own Windows environment")
    if (( kind_portable )); then steps+=("Copying the program"); else steps+=("Installing: follow the steps in the installer's own window"); fi
    steps+=("Adding it to your app menu")
    pui_open "$title" "${steps[@]}"
    if ! runtime_installed; then pui_step "$s"; ensure_runtime; s=$((s + 1)); fi
    if [[ -z "$existing" ]]; then
        pui_step "$s"; pui_run create_prefix || { app_delete; fail "Creating the Windows environment didn't work.\n\nPlease try again, or save a help report."; }
        s=$((s + 1))
    elif ! prefix_current; then pui_run update_prefix; fi

    pui_step "$s"
    since="$(date +%s)"; rc=0
    if [[ "$IN_KIND" == zip ]]; then
        local dir inner; dir="$(portable_dir)"
        mkdir -p "$dir"
        pui_run py unzip "$file" "$dir" || { [[ -z "$existing" ]] && app_delete; fail "Couldn't unpack that .zip file."; }
        inner="$(find "$dir" -maxdepth 2 -type f \( -iname 'setup*.exe' -o -iname '*setup.exe' -o -iname '*install*.exe' -o -iname '*.msi' \) | head -n1)"
        if [[ -n "$inner" ]]; then
            pui_on_top no; run_installer "$inner"; rc=$?; pui_on_top yes
        fi
    elif (( kind_portable )); then
        pui_run copy_portable "$file" || { app_delete; fail "Couldn't copy the program. Is the disk full?"; }
    else
        pui_on_top no
        pui_headline "Follow the steps in the installer's own window. If you don't see it, look in the taskbar."
        run_installer "$file"; rc=$?
        pui_headline "Please leave this window open. It closes by itself when everything is done."
        pui_on_top yes
    fi
    s=$((s + 1))
    pui_step "$s"
    found="$(find_programs "$( (( kind_portable )) && echo 0 || echo "$since")")"
    if [[ -z "$found" && -n "$existing" ]]; then finish_app; return 0; fi
    if [[ -z "$found" ]]; then
        log "No programs found (installer code $rc)"
        pui_close
        choice="$(ui_list "<b>$(esc "$APP_NAME") doesn't seem to be installed.</b>\n\nThe installer was cancelled or didn't work, or the program is in an unusual place." \
            "Choose the program myself" "Save a help report" "Remove what's there")" || choice="Remove"
        case "$choice" in
            Choose*) pick_program_by_hand && { finish_app; return 0; }
                     ui_info "It's kept in $TOOL_NAME, so you can try again from there."; conf_set status incomplete ;;
            Save*)   report_flow "$APP_ID"; conf_set status incomplete ;;
            *)       app_delete ;;
        esac
        return 1
    fi
    choose_programs "$found"
    finish_app
}

pick_program_by_hand() {   # the person points at the .exe
    local f
    f="$(Z --file-selection --title="Choose the program" --filename="$PREFIX/drive_c/ " --file-filter="Programs | *.exe *.EXE *.Exe")" || return 1
    [[ "$f" == "$PREFIX"/* && -f "$f" ]] || return 1
    { prog_list | cut -f2-; printf '%s\t%s\t\t%s\t%s,0\n' "$APP_NAME" "$f" "$(dirname "$f")" "$f"; } | prog_set
}

# ----------------------------------------------------------------------------
# Opening programs and links
# ----------------------------------------------------------------------------
LAUNCHED=0         # a program was opened: the menu doesn't come back after it closes
launch_app() {   # launch_app ID [ENTRY]
    app_select "$1" || { ui_error "This program isn't installed any more."; return 1; }
    local row args=() rc t0 choice
    row="$(prog_row "${2:-}")"; [[ -n "$row" ]] || row="$(prog_list | head -n1)"
    if [[ -z "$row" ]]; then
        if [[ "$(conf_get recipe)" == fusion ]]; then fusion_flow; else app_page "$1"; fi
        return
    fi
    read_row "$row"
    if [[ ! -f "$P_EXE" && "$(conf_get recipe)" != fusion ]]; then   # an update moved it: look again
        local found line; found="$(find_programs)"
        line="$(awk -F'\t' -v n="$P_NAME" '$1 == n {print; exit}' <<<"$found")"
        if [[ -n "$line" ]]; then
            log "$P_NAME has moved; updating its entries"
            { prog_list | awk -F'\t' -v k="$P_KEY" '$1 != k' | cut -f2-; printf '%s\n' "$line"; } | prog_set
            row="$(awk -F'\t' -v n="$P_NAME" '$2 == n {print; exit}' "$APP/programs")"; read_row "$row"
        else
            ui_error "<b>$(esc "$P_NAME")</b> isn't there any more. You can install it again, or remove it, in $TOOL_NAME."
            return 1
        fi
    fi
    if ! runtime_installed && [[ ! -x "$RUNTIMES/$(conf_get wine)/bin/wine" ]]; then
        take_lock
        pui_open "Getting $APP_NAME ready" "Downloading Wine, which runs Windows programs (about 180 MB)"
        pui_step 0; ensure_runtime; pui_close; release_lock
    fi
    if ! prefix_current && ! app_running; then
        pui_open "Getting $APP_NAME ready" "Updating its Windows environment"
        pui_run update_prefix; pui_close
    fi
    wine_env; gpu_env
    if ! app_running; then
        [[ -f "$APP_LOG" ]] && mv -f "$APP_LOG" "$APP_LOG.old"   # a new log for a new start
    fi
    [[ "$(conf_get recipe)" == fusion ]] && fusion_before_launch
    log "Opening $P_NAME (gpu: $(conf_get gpu || true), dxvk: $(conf_get dxvk || true))"
    mapfile -d '' -t args < <(py split "$P_ARGS")
    local cls; cls="$(basename "$P_EXE")"
    raise_class_bg "${cls,,}" 60
    bg links_later
    cd "$P_FOLDER" 2>/dev/null || cd "$(dirname "$P_EXE")" || return 1
    release_lock
    t0="$(date +%s)"; LAUNCHED=1
    rm -f "$APP/.stopped"
    # (Electron programs crash at startup if stdin/stdout/stderr aren't real files)
    wine "$P_EXE" "${args[@]}" </dev/null >>"$APP_LOG" 2>&1
    rc=$?
    # Closed by itself right away? Say so, instead of leaving nothing on the screen
    if (( rc != 0 && $(date +%s) - t0 < 10 )); then
        sleep 1
        if ! app_running && [[ ! -e "$APP/.stopped" ]]; then
            log "$P_NAME closed after $(( $(date +%s) - t0 )) s with code $rc"
            choice="$(ui_list "<b>$(esc "$P_NAME") closed right after starting.</b>\n\nSome programs need different settings, and some don't work with Wine at all." \
                "Open its settings" "Save a help report" "Close")" || return 1
            case "$choice" in Open*) app_page "$1" ;; Save*) report_flow "$1" ;; esac
        fi
    fi
    return 0
}

links_later() {   # (background) some programs register their sign-in links the first time they run
    sleep "${AAL_LINKS_DELAY:-45}"
    [[ -d "$APP" ]] && register_links
}

open_url() {   # open_url ID URL  (the link may hold a sign-in code: never log it)
    app_select "$1" || return 1
    local url="$2" scheme cmd=() exe
    scheme="${url%%:*}"; scheme="${scheme,,}"
    [[ "$scheme" =~ ^[a-z][a-z0-9+.-]+$ ]] || return 1
    if [[ "$scheme" == adskidmgr && "$(conf_get recipe)" == fusion ]]; then
        exe="$(newest_file AdskIdentityManager.exe)"
        [[ -n "$exe" ]] && cmd=("$exe" "$url")
    fi
    if (( ${#cmd[@]} == 0 )); then mapfile -d '' -t cmd < <(py scheme-cmd "$PREFIX" "$scheme" "$url" 2>/dev/null); fi
    if (( ${#cmd[@]} == 0 )); then log "No program for $scheme:// links"; ui_error "$(esc "$APP_NAME") can't open this link."; return 1; fi
    log "Handing a $scheme:// link to $(basename "${cmd[0]}")"
    wine_env; gpu_env
    release_lock
    exec wine "${cmd[@]}" </dev/null >/dev/null 2>&1
}

# ----------------------------------------------------------------------------
# A program's page
# ----------------------------------------------------------------------------
gl_driver() {   # what OpenGL programs get in the selected prefix, "RENDERER | OpenGL VERSION"
    [[ -f "$WINE_PARTS/glcheck.exe" ]] || return 1
    local f="$APP/glcheck.exe"
    cp -f "$WINE_PARTS/glcheck.exe" "$f" || return 1     # (the AppImage's own folder isn't visible to every process)
    ( wine_env; gpu_env; WINEDEBUG=-all timeout 40 wine "$f" 2>/dev/null </dev/null | tr -d '\r' | grep -m1 'OpenGL' )
    rm -f "$f"
}

gpu_check_flow() {   # measures, with the kernel's own counters, whether the running program uses the graphics card
    if ! app_running; then
        ui_info "Open $(esc "$APP_NAME") first, with something in the 3D view. Then choose this again."
        return 0
    fi
    ui_question "<b>Is the graphics card used?</b>\n\nAfter you click Start, go to $(esc "$APP_NAME") and keep turning the model around for 15 seconds." "Start" "Cancel" || return 0
    local gl rows name driver card busy mem cpu best=0 open=0 text="" soft='llvmpipe|softpipe|swrast|GDI Generic|SVGA3D' model
    pui_open "Checking the graphics card" "Keep turning the model around in $APP_NAME"
    pui_on_top no
    pui_step 0
    gl="$(gl_driver)"
    rows="$(py gpu "$PREFIX" "${AAL_GPU_SECONDS:-15}" 2>>"$LOG")"
    pui_close
    log "Graphics check: OpenGL: ${gl:-?}; $(tr '\t\n' ' ;' <<<"$rows")"
    while IFS=$'\t' read -r name driver card busy mem cpu; do
        [[ -n "$name" ]] || continue
        model="$(lspci -s "${card#0000:}" 2>/dev/null | sed 's/.*\[\(.*\)\] *(rev.*/\1/; s/^[^ ]* //' | head -n1)"
        open=1
        text+="\n• $(esc "$name"): on $(esc "${model:-$driver}"), ${mem} MB video memory, ${busy}% busy; processor ${cpu}%"
        (( ${busy%.*} > best )) && best="${busy%.*}"
    done <<<"$rows"
    text="OpenGL driver: $(esc "${gl:-unknown}")\n${text}"
    if grep -qiE "$soft" <<<"$gl"; then
        ui_info "<b>No: OpenGL runs on the processor.</b>\n\nThe graphics driver for OpenGL seems to be missing. Install your distribution's Mesa or NVIDIA driver.\n\n$text"
    elif (( best >= 1 )); then
        ui_info "<b>Yes, the graphics card is doing the work.</b>\n\n$text"
    elif (( open )); then      # some drivers don't count per program (NVIDIA's; AMD's with user queues)
        ui_info "<b>Yes, $(esc "$APP_NAME") uses the graphics card.</b>\n\nThe driver didn't report how busy $(esc "$APP_NAME") alone keeps it, or the model wasn't moving.\n\n$text"
    else
        ui_info "<b>Couldn't measure it.</b>\n\nNo program of $(esc "$APP_NAME") was seen using the graphics card. Please save a help report: it shows what the check found.\n\n$text"
    fi
}

graphics_flow() {
    local choice items=() cur state
    while :; do
        items=()
        if [[ "$(conf_get dxvk)" == on ]]; then cur="Direct3D through Vulkan (DXVK)"; else cur="Wine's own Direct3D"; fi
        state="Direct3D: $cur"
        if [[ "$(conf_get recipe)" == fusion ]]; then
            if [[ "$(conf_get view3d)" == VirtualDeviceDx11 ]]; then
                state+="\nFusion's 3D view: Direct3D 11"; items+=("3D view: use OpenGL (default)")
            else
                state+="\nFusion's 3D view: OpenGL"; items+=("3D view: try Direct3D 11 (can be faster; bodies may stay invisible)")
            fi
            if [[ "$(conf_get hidewine)" == off ]]; then items+=("Hide Wine from Fusion (no \"Unsupported OS\" message)")
            else items+=("Don't hide Wine from Fusion (if it misbehaves since version 1.1)"); fi
            if [[ "$(conf_get webgpu)" == off ]]; then
                state+="\nFusion's web pages: without the graphics card"; items+=("Web pages: use the graphics card (default)")
            else
                state+="\nFusion's web pages: with the graphics card"; items+=("Web pages: don't use the graphics card (if Fusion hangs after sign-in)")
            fi
        elif [[ "$(conf_get dxvk)" == on ]]; then items+=("Use Wine's own Direct3D")
        else items+=("Use Direct3D through Vulkan (DXVK): usually faster for 3D programs"); fi
        items+=("Check that the graphics card is used")
        if nvidia_hybrid; then
            if [[ "$(conf_get gpu)" == nvidia ]]; then state+="\nGraphics card: NVIDIA"; items+=("Let the system choose the graphics card")
            else state+="\nGraphics card: chosen by the system"; items+=("Always use the NVIDIA graphics card"); fi
        fi
        choice="$(ui_list "<b>Graphics for $(esc "$APP_NAME")</b>\n\n$state\n\nChanges work from the next start." "${items[@]}" "Back")" || return 0
        if [[ "$choice" == *Direct3D\ through* || "$choice" == *own\ Direct3D* ]] && app_running; then
            ui_question "<b>$(esc "$APP_NAME") is open.</b>\n\nIt has to close first. Save your work." "Close it" "Cancel" || continue
            stop_app
        fi
        case "$choice" in
            "Check that"*)             gpu_check_flow ;;
            "3D view: use OpenGL"*)    conf_set view3d VirtualDeviceGLCore ;;
            "3D view: try Direct3D"*)  conf_set view3d VirtualDeviceDx11 ;;
            "Hide Wine"*)              conf_set hidewine "" ;;
            "Don't hide Wine"*)        conf_set hidewine off ;;
            "Web pages: use the"*)     conf_set webgpu "" ;;
            "Web pages: don't"*)       conf_set webgpu off ;;
            "Use Wine's own"*)         pui_open "Changing graphics" "Switching to Wine's own Direct3D"; pui_run dxvk_off; pui_close ;;
            "Use Direct3D through"*)   pui_open "Changing graphics" "Installing DXVK"
                                       if pui_run dxvk_on; then pui_close; else pui_close; ui_error "DXVK couldn't be installed. Is the internet connected?"; fi ;;
            "Let the system"*)         conf_set gpu "" ;;
            "Always use the NVIDIA"*)  conf_set gpu nvidia ;;
            *) return 0 ;;
        esac
    done
}

parts_flow() {   # Microsoft parts some programs ask for
    local labels=("Visual C++ 2015-2022 runtime (MSVCP140.dll, VCRUNTIME140.dll)" ".NET Desktop Runtime 8" ".NET Framework 4.8 (takes a while)"
                  "Microsoft fonts (Arial, Times New Roman, ...)" "Microsoft's shader compiler (d3dcompiler_47)" "MSXML 6")
    local verbs=(vcrun2022 dotnetdesktop8 dotnet48 corefonts d3dcompiler_47 msxml6) names i bad="" todo=() tl=()
    names="$(ui_check "<b>Add Windows parts to $(esc "$APP_NAME")</b>\n\nIf the program says something is missing, tick it here. The files come from Microsoft." "${labels[@]/#/-}")" || return 0
    for i in "${!labels[@]}"; do grep -qxF -- "${labels[$i]}" <<<"$names" && { todo+=("${verbs[$i]}"); tl+=("${labels[$i]}"); }; done
    (( ${#todo[@]} )) || return 0
    if app_running; then
        ui_question "<b>$(esc "$APP_NAME") is open.</b>\n\nIt has to close first. Save your work." "Close it" "Cancel" || return 0
        stop_app
    fi
    take_lock
    pui_open "Adding Windows parts" "${tl[@]}"
    for i in "${!todo[@]}"; do pui_step "$i"; tricks "${todo[$i]}" || bad+="\n• $(esc "${tl[$i]}")"; done
    pui_close; release_lock
    if [[ -n "$bad" ]]; then ui_error "These couldn't be installed:\n$bad"
    else ui_info "Done. Open $(esc "$APP_NAME") to try it."; fi
}

app_page() {   # app_page ID
    app_select "$1" || { ui_error "This program isn't installed any more."; return 1; }
    local choice items row found state file since
    while :; do
        [[ -d "$APP" ]] || return 0
        items=(); state=""
        if [[ "$(conf_get status)" != ready ]]; then
            state="\n\nThe installation didn't finish."
            if [[ "$(conf_get recipe)" == fusion ]]; then items+=("Continue the setup"); else items+=("Choose the program myself"); fi
        else
            while IFS= read -r row; do [[ -n "$row" ]] && { read_row "$row"; items+=("Open $P_NAME"); }; done < <(prog_list)
        fi
        [[ "$(conf_get recipe)" == fusion && "$(conf_get status)" == ready ]] && items+=("Sign-in problems...")
        items+=("Graphics...")
        if [[ "$(conf_get recipe)" != fusion ]]; then
            items+=("Menu entries..." "Install something else into it (an update or add-on)...")
        fi
        items+=("Add Windows parts (Visual C++, .NET, fonts)..." "Force it to stop (if it hangs)" "Open its files (C: drive)" "Wine settings" "Save a help report to the Desktop" "Uninstall")
        choice="$(ui_list "<b>$(esc "$APP_NAME")</b>$state" "${items[@]}")" || return 0
        case "$choice" in
            "Continue the setup") fusion_flow; return ;;
            "Choose the program myself") pick_program_by_hand && conf_set status ready ;;
            "Open its files"*) xdg-open "$PREFIX/drive_c" >/dev/null 2>&1 & ;;
            "Open "*)
                row="$(awk -F'\t' -v n="${choice#Open }" '$2 == n {print $1; exit}' "$APP/programs")"
                launch_app "$APP_ID" "$row"; return ;;
            "Sign-in problems...") fusion_signin_flow && return ;;
            "Graphics...") graphics_flow ;;
            "Menu entries...")
                found="$(find_programs)"
                if [[ -n "$found" ]]; then choose_programs "$found"; fi
                ui_question "The menu entries are up to date.\n\nIs a program missing?" "Choose it myself" "No" && pick_program_by_hand ;;
            "Install something else"*)
                file="$(ui_file "Choose the installer")" || continue
                inspect_file "$file" && [[ "$IN_KIND" == exe || "$IN_KIND" == msi ]] || { ui_error "Choose an .exe or .msi file."; continue; }
                take_lock
                pui_open "Installing into $APP_NAME" "Follow the steps in the installer's own window" "Updating your app menu"
                pui_step 0; pui_on_top no
                since="$(date +%s)"
                run_installer "$file"
                pui_on_top yes; pui_step 1
                found="$(find_programs "$since")"
                pui_close; release_lock
                [[ -n "$found" ]] && choose_programs "$found"
                ui_info "Done." ;;
            "Add Windows parts"*) parts_flow ;;
            "Force it to stop"*)
                ui_question "This closes $(esc "$APP_NAME") at once. Work that isn't saved is lost." "Stop it" "Cancel" && { stop_app; ui_info "$(esc "$APP_NAME") has stopped."; } ;;
            "Wine settings") ( wine_env; exec wine winecfg ) </dev/null >>"$APP_LOG" 2>&1 ;;
            "Save a help report"*) report_flow "$APP_ID" ;;
            "Uninstall") uninstall_flow "$APP_ID"; return ;;
            *) return 0 ;;
        esac
    done
}

uninstall_flow() {   # uninstall_flow ID
    app_select "$1" || { ui_error "This program isn't installed any more."; return 1; }
    local size name; size="$(du -sh "$APP" 2>/dev/null | cut -f1)"
    ui_question "<b>Uninstall $(esc "$APP_NAME")?</b>\n\nThis removes the program, its settings and its whole Windows environment${size:+ ($size)}.\n\nFiles you saved in your own folders (Documents, Downloads and so on) stay. Files saved only on the program's own C: drive are deleted." \
        "Uninstall" "Keep it" || return 0
    take_lock
    name="$APP_NAME"
    pui_open "Uninstalling $name" "Removing $name"
    app_delete
    pui_close; release_lock
    ui_info "<b>$(esc "$name") is uninstalled.</b>"
}

# ----------------------------------------------------------------------------
# Help report
# ----------------------------------------------------------------------------

report_flow() {   # report_flow [ID]
    local desk out id; desk="$(desktop_dir)"; [[ -d "$desk" ]] || desk="$HOME"
    out="$desk/annoying-apps-help-report.txt"
    detect_distro
    {
        echo "== $TOOL_NAME $TOOL_VERSION help report — $(date) =="
        echo "System:         $DISTRO_NAME ($(uname -r)), glibc $(ldd --version 2>/dev/null | head -n1 | grep -oE '[0-9.]+$')"
        echo "Desktop:        ${XDG_CURRENT_DESKTOP:-?} / ${XDG_SESSION_TYPE:-?}"
        echo "Graphics:       $(gpu_list | sed 's/^[^ ]* //' | paste -sd';')"
        echo "NVIDIA driver:  $(head -n1 /proc/driver/nvidia/version 2>/dev/null | grep -oE '[0-9]{3}\.[0-9.]+' | head -n1 || true)"
        echo "Vulkan:         $(if have vulkaninfo; then vulkaninfo --summary 2>/dev/null | grep -E 'deviceName|apiVersion' | sed 's/^[ \t]*//' | paste -sd';'; else echo '(vulkaninfo not installed)'; fi)"
        echo "Wine (ours):    $(if runtime_installed; then "$RUNTIME/bin/wine" --version 2>&1; else echo 'not installed'; fi); patched files: $(cd "$RUNTIME/lib/wine" 2>/dev/null && ls -d x86_64-*/*.original x86_64-*/*.unsuitable 2>/dev/null | paste -sd' ')"
        echo "Wine (system):  $(PATH="$ORIG_PATH" wine --version 2>/dev/null || echo 'not installed')"
        echo "Disk free:      $(df -Ph "$HOME" | awk 'NR == 2 {print $4}')"
        for id in ${1:-$(app_ids)}; do
            app_select "$id" || continue
            echo; echo "======== $APP_NAME ($id) ========"
            grep -v '^links=' "$APP/app.conf"
            echo "links=$(conf_get links)"
            echo "Size: $(du -sh "$APP" 2>/dev/null | cut -f1)"
            echo "-- Entries --"; prog_list | sed "s|$PREFIX/drive_c|C:|g"
            echo "-- Running --"; app_procs all
            echo "-- Graphics card use (3 seconds: name, driver, card, busy %, MB, processor %) --"; app_running && py gpu "$PREFIX" 3 2>&1
            if [[ "$(conf_get recipe)" == fusion ]]; then
                echo "-- Fusion --"
                echo "Program: $(fusion_exe | sed "s|$PREFIX/drive_c|C:|")"
                echo "WebView2: $(newest_file msedgewebview2.exe | sed "s|$PREFIX/drive_c|C:|")"
                echo "Time here: $(date '+%F %T %Z'), clock synchronized: $(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo '?')"
                echo "-- Autodesk's own logs --"; py fusion-logs "$PREFIX"
            fi
            echo "-- Program log (last 120 lines) --"; tail -n 120 "$APP_LOG" 2>/dev/null | cut -c1-300
            echo "-- Program log before that (last 40 lines) --"; tail -n 40 "$APP_LOG.old" 2>/dev/null | cut -c1-300
        done
        if [[ -z "${1:-}" ]] && cricut_installed; then
            echo; echo "======== Cricut Design Space ========"; run_cricut report-text
        fi
        echo; echo "-- $TOOL_NAME log (last 150 lines) --"; tail -n 150 "$LOG" 2>/dev/null | cut -c1-300
    } 2>&1 | redact >"$out"
    ui_info "<b>Help report saved</b>\n\n$(esc "$out")\n\nIt holds system details and logs. Links with sign-in codes are removed."
}

installed_list() {   # NAME (made unique) and ID, tab separated
    local id name used=$'\n' n
    for id in $(app_ids); do
        name="$(app_name_of "$id")"; name="${name:-$id}"; n=2
        if [[ "$used" == *$'\n'"$name"$'\n'* ]]; then while [[ "$used" == *$'\n'"$name ($n)"$'\n'* ]]; do n=$((n + 1)); done; name="$name ($n)"; fi
        used+="$name"$'\n'
        printf '%s\t%s\n' "$name" "$id"
    done
}
