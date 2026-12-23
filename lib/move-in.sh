# shellcheck shell=bash disable=SC2034,SC2120,SC2119
# Moving in from the two tools this one replaces. Loaded by annoying-apps.sh.
#
# "Windows App Manager" and "Cricut Linux Manager" kept their programs in their
# own folders. Those are moved into this tool's folder, with sign-ins and
# settings, and the menu entries are pointed here. Nothing is copied or
# downloaded again. Every step can be repeated, so an interruption does no harm.

OLD_WINDOWS="$XDG_DATA/windows-app-manager"
OLD_CRICUT="$XDG_DATA/cricut-linux-manager"

old_tools_present() { [[ -d "$OLD_WINDOWS" || -d "$OLD_CRICUT" || -f "$DATA/.moving" ]]; }

old_programs_running() {   # prints what has to be closed first
    local d fd
    for d in "$OLD_WINDOWS"/apps/*/prefix; do
        [[ -d "$d" && -n "$(py procs "$d" 2>/dev/null)" ]] && ( STATE="$(dirname "$d")/app.conf"; state_get name )
    done
    [[ -d "$OLD_CRICUT" ]] && pgrep -f -i 'Cricut Design Space\.exe' >/dev/null 2>&1 && echo "Cricut Design Space"
    for d in "$OLD_WINDOWS" "$OLD_CRICUT"; do   # the old tool itself, busy with something
        [[ -f "$d/.lock" ]] || continue
        exec {fd}<"$d/.lock"
        if ! flock -n "$fd"; then [[ "$d" == "$OLD_WINDOWS" ]] && echo "Windows App Manager" || echo "Cricut Linux Manager"; fi
        exec {fd}<&-
    done
    return 0
}

move_in() {   # returns 1 if it couldn't be done now
    old_tools_present || return 0
    local busy d to id moved=()
    while busy="$(old_programs_running)"; [[ -n "$busy" ]]; do
        ui_question "<b>Your programs move to $TOOL_NAME.</b>\n\nIt replaces the older tools. Everything stays as it is, sign-ins included, but these have to be closed first:\n\n$(esc "$busy")\n\nSave your work, close them, then click Continue." \
            "Continue" "Not now" || return 1
    done
    take_lock
    log "Moving in from the older tools"
    mkdir -p "$DATA/apps" "$DATA/wine"
    : >"$DATA/.moving"

    if [[ -d "$OLD_WINDOWS" ]]; then
        for d in "$OLD_WINDOWS"/wine/* "$OLD_WINDOWS"/apps/*; do
            [[ -d "$d" ]] || continue
            to="$DATA/$(basename "$(dirname "$d")")/$(basename "$d")"
            [[ -e "$to" ]] || mv "$d" "$to" || { move_failed "$d"; return 1; }
        done
        set_aside "$OLD_WINDOWS" "$(compgen -G "$OLD_WINDOWS/apps/*")"
    fi
    if [[ -d "$OLD_CRICUT" ]]; then
        if ! cricut_installed; then
            [[ -e "$CRICUT_HOME" ]] && set_aside "$CRICUT_HOME" "an unfinished setup"
            mv "$OLD_CRICUT" "$CRICUT_HOME" || { move_failed "$OLD_CRICUT"; return 1; }
            rm -f "${CRICUT_HOME:?}"/{Cricut-Linux-Manager.AppImage,cricut-linux-manager.sh,helper-icon.png,manager.log,.lock}
        else
            set_aside "$OLD_CRICUT" "Cricut Design Space"
        fi
    fi

    # Point everything at the new places
    integrate_tool
    rm -f "${APP_DIR:?}"/{windows-app-manager,cricut-linux-manager}.desktop
    for id in $(app_ids); do
        app_select "$id" || continue
        [[ -f "$APP/programs" ]] && sed -i "s|$OLD_WINDOWS/|$DATA/|g" "$APP/programs"
        rm -f "${APP_DIR:?}/wam-$id.links.desktop"      # (so it's written again)
        [[ -s "$APP/programs" ]] && write_app_entries
        moved+=("$APP_NAME")
    done
    if cricut_installed; then
        run_cricut adopt "$OLD_CRICUT"                  # (releases the lock)
        moved+=("Cricut Design Space")
    fi
    rm -f "${DATA:?}/.moving"
    release_lock
    log "Moved in: ${moved[*]:-nothing}"
    (( ${#moved[@]} > 0 )) && ui_info "<b>Your programs have moved in.</b>\n\n$(esc "$(printf '• %s\n' "${moved[@]}")")\n\nOpen them from the app menu as before. You can delete the old Cricut Linux Manager and Windows App Manager files."
    return 0
}

move_failed() {
    log "Couldn't move $1"
    release_lock
    ui_error "Moving your programs to $TOOL_NAME didn't work. Nothing is lost: they're still in\n\n$(esc "$1")"
}

# What's left of an old folder: removed if no programs are in it, otherwise kept under another name.
set_aside() {   # set_aside FOLDER WHAT'S_IN_IT
    [[ -d "${1:?}" ]] || return 0
    if [[ -z "$2" ]]; then rm -rf "${1:?}"; return 0; fi
    local to="$1.not-moved"; [[ -e "$to" ]] && to+="-$(date +%s)"
    mv "$1" "$to"
    log "Already here, so not moved: the old copy is in $to"
}
