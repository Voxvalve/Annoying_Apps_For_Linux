# shellcheck shell=bash disable=SC2034,SC2120,SC2119
# Shared by everything in this tool: dialogs, the progress window, downloads,
# administrator rights, and updates of the tool itself. Loaded by annoying-apps.sh.

# ----------------------------------------------------------------------------
# Small helpers
# ----------------------------------------------------------------------------
have() { command -v "$1" >/dev/null 2>&1; }

log() {
    mkdir -p "$DATA"
    printf '[%s] %s\n' "$(date '+%F %T')" "$*" >>"$LOG"
}

state_get() {
    [[ -f "$STATE" ]] || return 0
    sed -n "s/^$1=//p" "$STATE" | tail -n1
}

state_set() {
    mkdir -p "$DATA" "$(dirname "$STATE")"
    touch "$STATE"
    local tmp
    tmp="$(mktemp "$DATA/.state.XXXXXX")"
    grep -v "^$1=" "$STATE" >"$tmp" || true
    printf '%s=%s\n' "$1" "$2" >>"$tmp"
    mv -f "$tmp" "$STATE"
}

version_gt() {   # true if $1 is a higher version than $2
    [[ -n "$1" && "$1" != "$2" ]] || return 1
    [[ -z "$2" ]] && return 0
    [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

desktop_dir() {
    local d=""
    have xdg-user-dir && d="$(xdg-user-dir DESKTOP 2>/dev/null)"
    [[ -n "$d" && "$d" != "$HOME" ]] || d="$HOME/Desktop"
    printf '%s' "$d"
}

esc() {   # escape text for zenity's Pango markup
    local s="$1"
    s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"
    printf '%s' "$s"
}

plain() {   # markup + \n escapes -> plain text (for kdialog, notifications, terminal)
    printf '%b' "$1" | sed 's/<[^>]*>//g; s/&lt;/</g; s/&gt;/>/g; s/&amp;/\&/g'
}

notify() {   # notify TITLE TEXT  (desktop notification; always shown on top)
    have notify-send || return 0
    local icon="$DATA/helper-icon.png"
    [[ -f "$icon" ]] || icon="application-x-executable"
    notify-send -a "$TOOL_NAME" -i "$icon" "$1" "$(plain "$2")" >/dev/null 2>&1 &
}

# Log lines that are noise to a person (graphics driver chatter, Wine fixmes)
LOG_NOISE='MESA|pci id for fd|dri2 screen|^[0-9a-f]{4}:(fixme|warn|err|trace):|^(info|warn|err): '

clean_lines() {   # makes log lines safe and readable for the progress window
    tr '\r' '\n' | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' \
        | grep -avE "$LOG_NOISE|^[[:space:]]*$" \
        | sed 's/^\[[0-9: -]*\] //' | tr -d '<>&\\' | cut -c1-110
}
last_log_line()  { tail -n 60 "$LOG" 2>/dev/null | clean_lines | grep -avE '^(RUN|RC)[:=]' | tail -n 1 | cut -c1-80; }
log_tail_clean() { tail -n 300 "$LOG" 2>/dev/null | clean_lines | tail -n "$1"; }

# ----------------------------------------------------------------------------
# One job at a time
# ----------------------------------------------------------------------------
LOCK_FD=""
try_lock() {
    [[ -n "$LOCK_FD" ]] && return 0
    mkdir -p "$DATA"
    exec {LOCK_FD}>"$DATA/.lock" || { LOCK_FD=""; return 1; }
    if ! flock -n "$LOCK_FD"; then
        exec {LOCK_FD}>&-
        LOCK_FD=""
        return 1
    fi
}
release_lock() {
    if [[ -n "$LOCK_FD" ]]; then exec {LOCK_FD}>&-; LOCK_FD=""; fi
    return 0
}
take_lock() {
    try_lock && return 0
    ui_info "$TOOL_NAME is already busy in another window. Please wait for it to finish."
    exit 0
}

# Start a helper in the background, without our lock or terminal
bg() { ( release_lock; "$@" ) </dev/null >/dev/null 2>&1 & }

# ----------------------------------------------------------------------------
# Bringing our windows to the front (KDE Plasma)
#
# On Plasma (Wayland), a window opened by a program running in the background
# isn't allowed to take focus, so it opens *behind* whatever you're using.
# We ask KWin (Plasma's window manager) to bring our windows forward through
# its scripting interface. Elsewhere these helpers do nothing.
# ----------------------------------------------------------------------------
is_kde() { [[ "${XDG_CURRENT_DESKTOP:-}" == *KDE* || -n "${KDE_FULL_SESSION:-}" ]]; }

kwin_raise_js() {   # kwin_raise_js PID CLASS_SUBSTRING KEEP_ABOVE(true|false)
    cat <<EOF
(function () {
    var wantPid = ${1:-0}, wantClass = "${2:-}", keep = ${3:-false};
    var plasma6 = (workspace.windowAdded !== undefined);
    function matches(w) {
        if (!w) return false;
        if (wantPid > 0 && w.pid === wantPid) return true;
        if (wantClass !== "" && String(w.resourceClass || "").toLowerCase().indexOf(wantClass) !== -1) return true;
        return false;
    }
    function bring(w) {
        if (w.minimized) w.minimized = false;
        if (keep) w.keepAbove = true;
        if (plasma6) workspace.activeWindow = w; else workspace.activeClient = w;
    }
    var list = (typeof workspace.windowList === "function") ? workspace.windowList()
             : (workspace.stackingOrder ? workspace.stackingOrder
             : ((typeof workspace.clientList === "function") ? workspace.clientList() : []));
    for (var i = list.length - 1; i >= 0; i--) {
        if (matches(list[i])) { bring(list[i]); return; }
    }
    var added = plasma6 ? workspace.windowAdded : workspace.clientAdded;
    var done = false;
    added.connect(function (w) {
        if (done || !matches(w)) return;
        done = true;
        bring(w);
    });
})();
EOF
}

kwin_script() {   # kwin_script JS SECONDS  (loads a KWin script, keeps it running, unloads it)
    is_kde && have gdbus || return 0
    local js="$1" secs="${2:-1}" file name id
    file="$(mktemp "${TMPDIR:-/tmp}/aal-kwin.XXXXXX.js")" || return 0
    printf '%s\n' "$js" >"$file"
    name="aal-$BASHPID-$RANDOM"
    id="$(gdbus call --session --dest org.kde.KWin --object-path /Scripting \
            --method org.kde.kwin.Scripting.loadScript "$file" "$name" 2>/dev/null | tr -dc '0-9-')"
    if [[ -n "$id" && "$id" != -* ]]; then
        gdbus call --session --dest org.kde.KWin --object-path "/Scripting/Script$id" \
                --method org.kde.kwin.Script.run >/dev/null 2>&1 \
            || gdbus call --session --dest org.kde.KWin --object-path "/$id" \
                --method org.kde.kwin.Script.run >/dev/null 2>&1
        sleep "$secs"
    fi
    gdbus call --session --dest org.kde.KWin --object-path /Scripting \
        --method org.kde.kwin.Scripting.unloadScript "$name" >/dev/null 2>&1
    rm -f "$file"
}

raise_pid_bg()   { is_kde || return 0; bg kwin_script "$(kwin_raise_js "$1" "" "${2:-false}")" "${3:-5}"; }
raise_class_bg() { is_kde || return 0; bg kwin_script "$(kwin_raise_js 0 "$1" false)" "${2:-30}"; }

# ----------------------------------------------------------------------------
# Dialogs (zenity first, kdialog as a fallback, terminal as last resort)
# ----------------------------------------------------------------------------
# While the progress window is open (it stays on top), dialogs stay on top too.
dialog_keep() { if [[ -n "$PUI_DIR" || -n "${AAL_KEEP_DIALOGS:-}" ]]; then echo true; else echo false; fi; }

Z() {   # zenity with our title, brought to the front; prints its output, returns its exit code
    local out rc zpid
    out="$(mktemp "${TMPDIR:-/tmp}/aal-z.XXXXXX")" || return 1
    zenity --title="$TOOL_NAME" "$@" <&0 >"$out" 2>/dev/null &
    zpid=$!
    raise_pid_bg "$zpid" "$(dialog_keep)"
    wait "$zpid"; rc=$?
    cat "$out"; rm -f "$out"
    return "$rc"
}

ui_info() {
    if have zenity; then Z --info --width=480 --text="$1" >/dev/null
    elif have kdialog; then kdialog --title "$TOOL_NAME" --msgbox "$(plain "$1")"
    else printf '\n%s\n' "$(plain "$1")"; fi
}

ui_error() {
    log "ERROR shown: $(plain "$1" | tr '\n' ' ')"
    notify "$TOOL_NAME — something went wrong" "$1"
    if have zenity; then Z --error --width=480 --text="$1" >/dev/null
    elif have kdialog; then kdialog --title "$TOOL_NAME" --error "$(plain "$1")"
    else printf '\n%s\n' "$(plain "$1")" >&2; fi
}

# ui_question TEXT [YES_LABEL] [NO_LABEL]  -> 0 for yes
ui_question() {
    local yes="${2:-Yes}" no="${3:-No}"
    if have zenity; then
        Z --question --width=480 --ok-label="$yes" --cancel-label="$no" --text="$1" >/dev/null
    elif have kdialog; then
        kdialog --title "$TOOL_NAME" --yes-label "$yes" --no-label "$no" --yesno "$(plain "$1")"
    elif [[ -t 0 ]]; then
        local a; printf '\n%s\n[%s/%s] ' "$(plain "$1")" "$yes" "$no" >&2; read -r a
        [[ "${a,,}" == y* || "$a" == "$yes" ]]
    else
        return 1
    fi
}

# ui_password TEXT OK CANCEL -> prints the password (never written to disk)
ui_password() {
    if have zenity; then
        raise_class_bg zenity 6
        zenity --title="$TOOL_NAME" --forms --width=520 --text="$1" --add-password="Password" \
            --ok-label="$2" --cancel-label="$3" 2>/dev/null
    elif have kdialog; then
        kdialog --title "$TOOL_NAME" --password "$(plain "$1")"
    elif [[ -t 0 ]]; then
        local p; printf '%s\n' "$(plain "$1")" >&2
        read -r -s -p "Password: " p; echo >&2
        printf '%s' "$p"
    else
        return 1
    fi
}

ui_entry() {   # ui_entry TEXT [PREFILLED] [OK_LABEL] -> prints what was typed  (zenity shows this text plain, without wrapping)
    if have zenity; then Z --entry --width=560 --text="$(plain "$1" | fold -s -w 78)" --entry-text="${2:-}" --ok-label="${3:-OK}"
    elif have kdialog; then kdialog --title "$TOOL_NAME" --inputbox "$(plain "$1")" "${2:-}"
    elif [[ -t 0 ]]; then local a; read -r -p "$(plain "$1") " a; printf '%s' "$a"
    else return 1; fi
}

list_height() {   # list_height TEXT ROWS ROW_HEIGHT
    local breaks="${1//[!\\]/}" h
    h=$(( 215 + 18 * (${#breaks} + ${#1} / 75) + $2 * $3 ))
    if (( h > 700 )); then h=700; fi
    echo "$h"
}

ui_list() {   # ui_list TEXT ITEM... -> prints the chosen item
    local text="$1"; shift
    if have zenity; then
        local out rc
        out="$(Z --list --width=560 --height="$(list_height "$text" $# 34)" --hide-header \
                 --text="$text" --column="Choice" "$@")"; rc=$?
        printf '%s' "${out%%|*}"
        return "$rc"
    elif have kdialog; then
        local args=() item
        for item in "$@"; do args+=("$item" "$item"); done
        kdialog --title "$TOOL_NAME" --menu "$(plain "$text")" "${args[@]}"
    else
        return 1
    fi
}

# ui_check TEXT ITEM...  (ITEM starts with + when ticked, - when not) -> ticked items, one per line
ui_check() {
    local text="$1" i=0 item rows=() h; shift
    h="$(list_height "$text" $# 44)"
    for item in "$@"; do
        i=$((i + 1))
        rows+=("$([[ "$item" == +* ]] && echo TRUE || echo FALSE)" "$i" "${item:1}")
    done
    local out rc
    out="$(Z --list --checklist --width=600 --height="$h" --hide-header --text="$text" --separator=$'\n' \
             --column="" --column="Nr" --column="Name" --hide-column=2 --print-column=2 "${rows[@]}")"; rc=$?
    (( rc == 0 )) || return "$rc"
    while IFS= read -r i; do [[ "$i" =~ ^[0-9]+$ ]] && { item="${!i}"; printf '%s\n' "${item:1}"; }; done <<<"$out"
    return 0
}

ui_file() {   # ui_file TITLE -> the chosen installer
    local start; start="$(xdg-user-dir DOWNLOAD 2>/dev/null)"
    [[ -d "$start" && "$start" != "$HOME" ]] || start="$HOME/Downloads"
    [[ -d "$start" ]] || start="$HOME"
    if have zenity; then
        # Start on the newest installer in Downloads. (With only a folder, zenity opens the folder
        # above it without the filter; a name that isn't there opens the right one.)
        local newest; newest="$(find "$start" -maxdepth 1 -type f \( -iname '*.exe' -o -iname '*.msi' \) -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -n1 | cut -d' ' -f2-)"
        Z --file-selection --title="$1" --filename="${newest:-$start/ }" \
            --file-filter="Windows programs | *.exe *.EXE *.Exe *.msi *.MSI *.zip *.ZIP" --file-filter="All files | *"
    elif have kdialog; then kdialog --title "$1" --getopenfilename "$start" "*.exe *.msi *.zip"
    else return 1; fi
}

# ----------------------------------------------------------------------------
# The progress window
#
# ONE window stays open for a whole job (setup, update, repair) instead of a
# new window per step, so it can't get lost behind other windows halfway.
# It shows a checklist of the steps, the time spent on the current step and
# the latest activity; "Show details" adds the live log to the same window.
# The job runs in this shell; a small background loop keeps the window up to
# date from a few files in $PUI_DIR.
# ----------------------------------------------------------------------------
PUI_DIR=""; PUI_PID=""

pui_put() {   # pui_put NAME VALUE
    [[ -n "$PUI_DIR" && -d "$PUI_DIR" ]] || return 0
    printf '%s' "$2" >"$PUI_DIR/.$1.tmp" && mv -f "$PUI_DIR/.$1.tmp" "$PUI_DIR/$1"
}
pui_get() { cat "$1/$2" 2>/dev/null; }

pui_open() {   # pui_open WINDOW_TITLE STEP...
    pui_close
    have zenity || return 0
    PUI_DIR="$(mktemp -d "${TMPDIR:-/tmp}/aal-ui.XXXXXX")" || { PUI_DIR=""; return 0; }
    pui_put title "$1"; shift
    pui_put steps "$(printf '%s\n' "$@")"
    pui_put current 0
    pui_put since "$(date +%s)"
    pui_put headline "Please leave this window open. It closes by itself when everything is done."
    : >"$PUI_DIR/open"
    ( release_lock; pui_daemon "$PUI_DIR" ) </dev/null >/dev/null 2>&1 &
    PUI_PID=$!
}

pui_step()     { pui_put current "$1"; pui_put status "${2:-}"; pui_percent ""; pui_put since "$(date +%s)"; }
pui_status()   { pui_put status "$1"; }
pui_headline() { pui_put headline "$1"; }
pui_percent() {
    [[ -n "$PUI_DIR" && -d "$PUI_DIR" ]] || return 0
    if [[ -n "$1" ]]; then pui_put percent "$1"; else rm -f "$PUI_DIR/percent"; fi
}
pui_done()   { pui_put current 999; pui_put headline "$1"; pui_put status "${2:-}"; pui_percent 99; }
pui_pause()  { [[ -n "$PUI_DIR" ]] || return 0; : >"$PUI_DIR/paused"; sleep 1; }
pui_on_top() {   # pui_on_top yes|no  (no: the installer's own window may cover the progress window)
    [[ -n "$PUI_DIR" ]] || return 0
    pui_pause
    if [[ "$1" == yes ]]; then rm -f "$PUI_DIR/nokeep"; else : >"$PUI_DIR/nokeep"; fi
    pui_resume
}
pui_resume() { [[ -n "$PUI_DIR" ]] && rm -f "$PUI_DIR/paused"; return 0; }

pui_close() {
    [[ -n "$PUI_DIR" ]] || return 0
    rm -f "$PUI_DIR/open"
    if [[ -n "$PUI_PID" ]]; then
        local _
        for _ in {1..30}; do kill -0 "$PUI_PID" 2>/dev/null || break; sleep 0.1; done
        kill "$PUI_PID" 2>/dev/null
    fi
    rm -rf "${PUI_DIR:?}"
    PUI_DIR=""; PUI_PID=""
}

pui_daemon() {   # (background) keeps the window open while $1/open exists
    local dir="$1" zpid out width button
    while [[ -e "$dir/open" ]]; do
        if [[ -e "$dir/paused" ]]; then sleep 0.3; continue; fi
        out="$dir/zenity-out"; : >"$out"
        if [[ -e "$dir/details" ]]; then width=780; button="Hide details"; else width=600; button="Show details"; fi
        pui_feed "$dir" | zenity --title="$(pui_get "$dir" title)" --progress --pulsate --auto-close \
            --no-cancel --width="$width" --extra-button="$button" --text="$(pui_text "$dir")" \
            >"$out" 2>/dev/null &
        zpid=$!
        raise_pid_bg "$zpid" "$([[ -e "$dir/nokeep" ]] && echo false || echo true)"
        wait "$zpid"
        [[ -e "$dir/open" ]] || break
        # Still working: the button was pressed (or the window was closed) -> show it again
        if grep -q "Show details" "$out"; then : >"$dir/details"
        elif grep -q "Hide details" "$out"; then rm -f "$dir/details"
        fi
        sleep 0.2
    done
}

pui_feed() {   # writes the window's content to zenity twice a second
    local dir="$1" pct mode=""
    while [[ -e "$dir/open" && ! -e "$dir/paused" ]]; do
        pct="$(pui_get "$dir" percent)"
        if [[ -n "$pct" ]]; then
            [[ "$mode" == pct ]] || { echo "pulsate:false"; mode=pct; }
            echo "$pct"
        elif [[ "$mode" != pulse ]]; then
            echo "pulsate:true"; mode=pulse
        fi
        printf '# %s\n' "$(pui_text "$dir")" || return 0
        sleep 0.5
    done
    echo 100
}

pui_text() {   # the window's text; zenity turns \n into new lines
    local dir="$1" nl='\n' out line i=0 cur status since el
    cur="$(pui_get "$dir" current)"; cur="${cur:-0}"
    status="$(pui_get "$dir" status | tr -d '\\')"; status="${status//$'\n'/"$nl"}"
    since="$(pui_get "$dir" since)"; since="${since:-$(date +%s)}"
    line="$(pui_get "$dir" headline | tr -d '\\')"
    out="${line//$'\n'/"$nl"}${nl}"
    while IFS= read -r line || [[ -n "$line" ]]; do   # (the last step has no newline after it)
        [[ -n "$line" ]] || continue
        if   (( i < cur ));  then out+="${nl}      ✓    $line"
        elif (( i == cur )); then out+="${nl}      ➜    $line"
        else                      out+="${nl}      ·     $line"
        fi
        i=$((i + 1))
    done < <(pui_get "$dir" steps)
    if (( cur < i )); then
        el=$(( $(date +%s) - since ))
        out+="${nl}${nl}$(printf '%d:%02d' $((el / 60)) $((el % 60)))"
        [[ -n "$status" ]] && out+="  ·  $status"
        line="$(last_log_line)"
        [[ -n "$line" ]] && out+="${nl}Latest: $line"
    elif [[ -n "$status" ]]; then
        out+="${nl}${nl}$status"
    fi
    if [[ -e "$dir/details" ]]; then
        out+="${nl}${nl}Details (latest lines of the log):"
        while IFS= read -r line; do out+="${nl}    $line"; done < <(log_tail_clean 14)
    fi
    printf '%s' "$out"
}

pui_run() {   # pui_run COMMAND...  (output goes to the log; never pass secrets as arguments)
    log "RUN: $*"
    "$@" >>"$LOG" 2>&1
    local rc=$?
    log "RC=$rc"
    return "$rc"
}

fail() {   # fail MESSAGE  -> closes the progress window, shows the error, stops
    pui_close
    ui_error "$1"
    exit 1
}

# download_file URL DEST -> 0 ok, 1 failed (progress shown in the progress window)
download_file() {
    local url="$1" dest="$2" total got pid rc
    mkdir -p "$(dirname "$dest")"
    rm -f "$dest.part"
    total="$(curl -fsSLI --max-time 20 "$url" 2>/dev/null | tr -d '\r' \
             | awk 'tolower($1)=="content-length:"{v=$2} END{print v+0}')"
    log "Downloading $url (size: ${total:-?})"
    curl -fsSL --retry 3 --connect-timeout 20 -o "$dest.part" "$url" 2>>"$LOG" &
    pid=$!
    while kill -0 "$pid" 2>/dev/null; do
        got=0; [[ -f "$dest.part" ]] && got="$(stat -c%s "$dest.part" 2>/dev/null || echo 0)"
        if (( total > 0 )); then
            pui_percent $(( got * 99 / total ))
            pui_status "$(( got / 1048576 )) MB of $(( total / 1048576 )) MB"
        else
            pui_status "$(( got / 1048576 )) MB downloaded"
        fi
        sleep 0.5
    done
    wait "$pid"; rc=$?
    pui_percent ""
    if (( rc != 0 )) || [[ ! -s "$dest.part" ]]; then
        rm -f "$dest.part"; log "Download failed (curl rc=$rc)"
        return 1
    fi
    mv -f "$dest.part" "$dest"
    log "Downloaded $(stat -c%s "$dest") bytes"
    return 0
}

# ----------------------------------------------------------------------------
# System and administrator rights
# ----------------------------------------------------------------------------
PKG=""; SERIAL_GROUP=""; DISTRO_NAME="your system"
detect_distro() {
    local file="${AAL_OS_RELEASE:-/etc/os-release}"   # (overridable for the test suite)
    [[ -r "$file" ]] || return 0
    # shellcheck disable=SC1090
    . "$file"
    DISTRO_NAME="${PRETTY_NAME:-${ID:-Linux}}"
    case " ${ID:-} ${ID_LIKE:-} " in
        *" fedora "*|*" nobara "*|*" rhel "*)
            PKG="dnf"; SERIAL_GROUP="dialout" ;;
        *" arch "*|*" cachyos "*|*" endeavouros "*|*" manjaro "*)
            PKG="pacman"; SERIAL_GROUP="uucp" ;;
    esac
}

ROOT_METHOD=""; ROOT_PW=""

sudo_check() {   # sudo_check PASSWORD -> 0 works, 1 wrong password, 2 this user may not use sudo
    local out
    out="$(printf '%s\n' "$1" | LC_ALL=C sudo -S -k -v -p '' 2>&1)" && return 0
    log "Password check failed: $(head -n1 <<<"$out" | cut -c1-120)"
    grep -qiE 'not in the sudoers|not allowed|may not run sudo' <<<"$out" && return 2
    return 1
}

# Asks for the password in our own window, checks it, and remembers how to get
# administrator rights. Returns 1 if the person cancels.
get_admin_rights() {   # get_admin_rights INTRO_TEXT [OK_LABEL]
    local intro="$1" ok="${2:-Start}" pw note="" tries=0 r
    if have sudo && sudo -n true >/dev/null 2>&1; then
        ROOT_METHOD="sudo-nopass"
        ui_question "$intro\n\nReady?" "$ok" "Not now"
        return
    fi
    if have sudo; then
        while (( tries < 3 )); do
            pw="$(ui_password "$note$intro\n\nTo continue, type the password you use to log in to this computer:" "$ok" "Not now")" || return 1
            if [[ -z "$pw" ]]; then note="<b>Please type your password.</b>\n\n"; continue; fi
            tries=$((tries + 1))
            sudo_check "$pw"; r=$?
            if (( r == 0 )); then ROOT_METHOD="sudo"; ROOT_PW="$pw"; return 0; fi
            (( r == 2 )) && break
            note="<b>That password didn't work. Please try again.</b>\n\n"
        done
        if (( tries >= 3 )); then
            ui_error "The password didn't work three times.\n\nPlease wait a few minutes before trying again: after several wrong passwords, the computer may block new tries for a while."
            return 1
        fi
    fi
    if have pkexec; then
        ROOT_METHOD="pkexec"
        ui_question "$intro\n\nYour computer will ask for an administrator password next." "$ok" "Not now"
        return
    fi
    ui_error "Installing the parts Windows programs need takes administrator rights, but there's no way to ask for a password on this computer."
    return 1
}

sha256_ok() { [[ "$(sha256sum "$1" 2>/dev/null | cut -d' ' -f1)" == "$2" ]]; }

fetch() {   # fetch URL FILE SHA256  (skips the download if the right file is there)
    [[ -f "$2" ]] && sha256_ok "$2" "$3" && return 0
    download_file "$1" "$2" || return 1
    sha256_ok "$2" "$3" && return 0
    log "Checksum mismatch: $1"; rm -f "$2"
    return 1
}

gpu_list() { lspci 2>/dev/null | grep -iE 'vga|3d controller|display controller'; }

py() { python3 -I "$HERE/winfiles.py" "$@"; }   # reads Windows files (see winfiles.py)

# A tool-wide setting (each program has its own state besides this one)
# Cricut Design Space runs on another Wine version and has its own versions of
# some functions, so its part (lib/cricut.sh) always runs as a separate process.
cricut_installed() { [[ -n "$(find "$CRICUT_HOME/prefix/drive_c/users" "$CRICUT_HOME/prefix/drive_c/Program Files" "$CRICUT_HOME/prefix/drive_c/Program Files (x86)" -type f -iname 'Cricut Design Space.exe' 2>/dev/null | head -n1)" ]]; }
run_cricut() { release_lock; bash "$MAIN_FILE" cricut "$@"; }

tool_get() { local STATE="$DATA/state"; state_get "$1"; }
tool_set() { local STATE="$DATA/state"; state_set "$1" "$2"; }

redact() {   # takes sign-in codes, tokens and e-mail addresses out of logs
    sed -E -e 's#([a-zA-Z][a-zA-Z0-9+.-]*:/{1,2}[^ "?]*\?)[^ "]*#\1(removed)#g' \
        -e 's/((code|token|secret|password|passwd|cookie|signature|api[_-]?key)["'"'"']?[=:][ "'"'"']*)[^&", '"'"']+/\1(removed)/gI' \
        -e 's/(bearer|basic) +[A-Za-z0-9._~+/=-]{8,}/\1 (removed)/gI' \
        -e 's/eyJ[A-Za-z0-9_-]{5,}[A-Za-z0-9._-]*/(removed)/g' \
        -e 's/[A-Za-z0-9._%+-]+(@|%40)[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/(e-mail)/g'
}

desktop_quote() {   # text for a quoted part of a .desktop Exec line
    local s="$1"
    s="${s//\\/\\\\\\\\}"; s="${s//\"/\\\\\"}"; s="${s//\`/\\\\\`}"; s="${s//\$/\\\\\$}"; s="${s//%/%%}"
    printf '"%s"' "$s"
}
one_line() { printf '%s' "$1" | tr '\n\r\t' '   ' | tr -d '\\'; }

# ----------------------------------------------------------------------------
# This tool itself: updates and its menu entry
# ----------------------------------------------------------------------------
LATEST_TOOL_TAG=""; LATEST_TOOL_VERSION=""

fetch_tool_release() {   # fetch_tool_release [timeout]
    local url tag
    if ! url="$(curl -fsLI -o /dev/null -w '%{url_effective}' --max-time "${1:-10}" "$REPO_URL/releases/latest" 2>/dev/null)"; then
        log "Couldn't check for a newer manager (offline, or the GitHub repository isn't public)"
        return 1
    fi
    [[ "$url" == */releases/tag/* ]] || { log "No manager release found"; return 1; }
    tag="${url##*/releases/tag/}"
    [[ "$tag" =~ ^v?[0-9]+(\.[0-9]+)*$ ]] || { log "Unexpected release tag: $tag"; return 1; }
    LATEST_TOOL_TAG="$tag"
    LATEST_TOOL_VERSION="${tag#v}"
}

# Returns 0 only if a newer manager was installed.
self_update() {   # self_update [interactive]
    local interactive="${1:-}"
    if [[ -z "${APPIMAGE:-}" ]]; then
        log "Running as a plain script; manager self-update skipped"
        return 1
    fi
    fetch_tool_release "$([[ -n "$interactive" ]] && echo 20 || echo 6)" || return 1
    version_gt "$LATEST_TOOL_VERSION" "$TOOL_VERSION" || return 1
    log "Manager update available: $TOOL_VERSION -> $LATEST_TOOL_VERSION"

    local base="$REPO_URL/releases/download/$LATEST_TOOL_TAG" tmp="$DATA/.manager-update" want got magic
    rm -f "$tmp"
    curl -fsSL --retry 2 --max-time 300 -o "$tmp" "$base/$ASSET_NAME" 2>>"$LOG" || { log "Manager download failed"; rm -f "$tmp"; return 1; }
    want="$(curl -fsSL --max-time 20 "$base/$ASSET_NAME.sha256" 2>>"$LOG" | awk '{print $1}' | tr 'A-F' 'a-f')"
    got="$(sha256sum "$tmp" | cut -d' ' -f1)"
    if [[ ${#want} -ne 64 || "$got" != "$want" ]]; then
        log "Manager update checksum mismatch (got $got, want ${want:-none})"; rm -f "$tmp"; return 1
    fi
    magic="$(head -c 11 "$tmp" | tail -c 3 | od -An -c | tr -d ' \n')"
    [[ "$magic" == "AI002" ]] || { log "Manager update isn't an AppImage"; rm -f "$tmp"; return 1; }

    chmod 755 "$tmp" && mv -f "$tmp" "$INSTALLED_TOOL" || { rm -f "$tmp"; return 1; }
    tool_set tool_version "$LATEST_TOOL_VERSION"
    log "Manager updated to $LATEST_TOOL_VERSION"
    return 0
}

maybe_self_update() {   # daily, silent
    local now last; now="$(date +%s)"; last="$(tool_get last_tool_check)"; last="${last:-0}"
    (( now - last < UPDATE_CHECK_INTERVAL )) && return 0
    tool_set last_tool_check "$now"
    if self_update; then
        notify "$TOOL_NAME" "Updated to version $LATEST_TOOL_VERSION"
    fi
    return 0
}

integrate_tool() {
    mkdir -p "$DATA" "$APP_DIR"
    if [[ "$SELF" != "$INSTALLED_TOOL" ]]; then
        if [[ -f "$INSTALLED_TOOL" ]] && version_gt "$(tool_get tool_version)" "$TOOL_VERSION"; then
            log "The installed copy ($(tool_get tool_version)) is newer than this one ($TOOL_VERSION); keeping it"
        else
            cp -f "$SELF" "$INSTALLED_TOOL.new" && chmod +x "$INSTALLED_TOOL.new" && mv -f "$INSTALLED_TOOL.new" "$INSTALLED_TOOL"
            tool_set tool_version "$TOOL_VERSION"
        fi
    fi
    [[ -f "$BUNDLED_ICON" ]] && cp -f "$BUNDLED_ICON" "$DATA/helper-icon.png"
    cat >"$APP_DIR/$MAIN_DESKTOP" <<EOF
[Desktop Entry]
Type=Application
Name=$TOOL_NAME
Comment=Cricut Design Space, Autodesk Fusion and other Windows programs on Linux
Exec=$(desktop_quote "$INSTALLED_TOOL") menu %f
Icon=$DATA/helper-icon.png
Terminal=false
Categories=Utility;
Keywords=windows;wine;exe;msi;install;fusion;cricut;
MimeType=application/x-ms-dos-executable;application/x-msdownload;application/vnd.microsoft.portable-executable;application/x-msi;
EOF
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    return 0
}
