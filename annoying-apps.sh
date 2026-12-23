#!/usr/bin/env bash
# ============================================================================
#  Annoying Apps for Linux (unofficial)
#
#  Gets Windows programs that don't want to run on Linux to run anyway, with
#  Wine. Guided setups for Cricut Design Space and Autodesk Fusion, and an
#  installer for any other Windows program. Every program gets its own separate
#  Windows environment (a "Wine prefix"), menu entries, settings, and an
#  uninstall that removes all of it again.
#  Made for Fedora, Nobara and CachyOS (other Fedora/Arch-based distros may work).
#
#  Double-click (or run with no arguments): the menu.
#
#  Commands (used by the menu entries; handy from a terminal too):
#      install [FILE]        install a Windows program (.exe, .msi, .zip)
#      fusion                guided setup of Autodesk Fusion
#      cricut [COMMAND]      Cricut Design Space. Commands: menu, setup, launch,
#                            update, fix-login, graphics, usb, repair, report,
#                            uninstall
#      launch APP [PROGRAM]  open an installed program
#      open-url APP URL      hand a link (a sign-in, for example) to a program
#      settings APP          a program's page: graphics, parts, stop, uninstall
#      uninstall APP         remove a program and its Windows environment
#      report [APP]          save a help report to the Desktop
#      list                  installed programs
#      --version
# ============================================================================

set -uo pipefail
ORIG_PATH="$PATH"   # (before our Wine is put in front)

TOOL_NAME="Annoying Apps for Linux"
TOOL_VERSION="2.0.0"   # raising it on the main branch publishes a release

REPO_URL="https://github.com/Voxvalve/Annoying_Apps_For_Linux"   # updates come from its releases
ASSET_NAME="Annoying-Apps-For-Linux-x86_64.AppImage"
UPDATE_CHECK_INTERVAL=$((24 * 3600))   # once a day

XDG_DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DATA="$XDG_DATA/annoying-apps-for-linux"
CRICUT_HOME="$DATA/cricut"      # Cricut Design Space: its Wine, prefix, downloads, settings
LOG="$DATA/manager.log"
STATE="$DATA/state"
APP_DIR="$XDG_DATA/applications"
MAIN_DESKTOP="annoying-apps-for-linux.desktop"

# Where this program lives right now (AppImage or plain script)
MAIN_FILE="$(readlink -f "${BASH_SOURCE[0]}")"
HERE="$(dirname "$MAIN_FILE")"
if [[ -n "${APPIMAGE:-}" ]]; then
    SELF="$APPIMAGE"
    INSTALLED_TOOL="$DATA/Annoying-Apps-For-Linux.AppImage"
else
    SELF="$MAIN_FILE"
    INSTALLED_TOOL="$SELF"      # a plain script is used from where it is
fi
BUNDLED_ICON="$HERE/assets/icon.png"

# shellcheck source=lib/core.sh
source "$HERE/lib/core.sh"
if [[ "${1:-}" == cricut || "${AAL_MODULE:-}" == cricut ]]; then
    # shellcheck source=lib/cricut.sh
    source "$HERE/lib/cricut.sh"
else
    # shellcheck source=lib/windows.sh
    source "$HERE/lib/windows.sh"
    # shellcheck source=lib/fusion.sh
    source "$HERE/lib/fusion.sh"
    # shellcheck source=lib/move-in.sh
    source "$HERE/lib/move-in.sh"
fi

# ----------------------------------------------------------------------------
# The menu
# ----------------------------------------------------------------------------
ADD_ANY="Install a Windows program..."
ADD_CRICUT="Install Cricut Design Space (guided setup)"
ADD_FUSION="Install Autodesk Fusion (guided setup)"

has_fusion() {
    local id
    for id in $(app_ids); do [[ "$(STATE="$APPS/$id/app.conf"; state_get recipe)" == fusion ]] && return 0; done
    return 1
}

main_menu() {
    local choice intro items installed id name
    while (( ! LAUNCHED )); do
        items=(); installed=()
        cricut_installed && installed+=("▸ Cricut Design Space")
        while IFS=$'\t' read -r name id; do [[ -n "$id" ]] && installed+=("▸ $name"); done < <(installed_list)
        cricut_installed || items+=("$ADD_CRICUT")
        has_fusion || items+=("$ADD_FUSION")
        items+=("$ADD_ANY" "More...")
        intro="What do you want to install? Every program gets its own separate Windows environment."
        (( ${#installed[@]} > 0 )) && intro="Choose a program to open it, change its settings or uninstall it."
        choice="$(ui_list "<b>$TOOL_NAME</b>\n\n$intro" ${installed[@]+"${installed[@]}"} "${items[@]}")" || return 0
        case "$choice" in
            "$ADD_ANY")     install_flow; release_lock ;;
            "$ADD_FUSION")  fusion_flow; release_lock ;;
            "$ADD_CRICUT")  run_cricut setup && return 0 ;;
            "▸ Cricut Design Space") run_cricut menu && return 0 ;;
            "▸ "*)
                id="$(installed_list | awk -F'\t' -v n="${choice#▸ }" '$1 == n {print $2; exit}')"
                [[ -n "$id" ]] && app_page "$id"; release_lock ;;
            "More...")      more_flow ;;
            *)              return 0 ;;
        esac
    done
}

more_flow() {
    local choice
    choice="$(ui_list "<b>$TOOL_NAME $TOOL_VERSION</b>" "Save a help report to the Desktop" "Check for a new version" "Remove $TOOL_NAME" "Back")" || return 0
    case "$choice" in
        Save*)   report_flow ;;
        Check*)  update_flow ;;
        Remove*) remove_tool_flow ;;
    esac
}

update_flow() {
    if self_update interactive; then
        ui_info "Updated to version $LATEST_TOOL_VERSION. Please open $TOOL_NAME again."
        exit 0
    elif [[ -z "${APPIMAGE:-}" ]]; then
        ui_info "This copy runs from its source files, so it doesn't update itself. Get the newest files from\n$REPO_URL"
    elif [[ -z "$LATEST_TOOL_VERSION" ]]; then
        ui_error "Couldn't check for a new version. Is the internet connected?"
    elif version_gt "$LATEST_TOOL_VERSION" "$TOOL_VERSION"; then
        ui_error "Version $LATEST_TOOL_VERSION is out, but downloading it didn't work. Please try again later."
    else
        ui_info "You have the newest version, $TOOL_VERSION."
    fi
}

remove_tool_flow() {
    local names id note="No Windows programs are installed with it."
    names="$( { cricut_installed && echo "• Cricut Design Space"; installed_list | cut -f1 | sed 's/^/• /'; } )"
    [[ -n "$names" ]] && note="This also uninstalls these programs, with everything on their C: drives:\n\n$(esc "$names")"
    ui_question "<b>Remove $TOOL_NAME?</b>\n\n$note" "Remove" "Keep it" || return 0
    take_lock
    pui_open "Removing $TOOL_NAME" "Removing your Windows programs"
    pui_step 0
    for id in $(app_ids); do app_select "$id" && app_delete; done
    [[ -d "$CRICUT_HOME" ]] && run_cricut remove
    rm -f "${APP_DIR:?}/${MAIN_DESKTOP:?}"
    pui_close
    release_lock
    rm -rf "${XDG_DATA:?}/annoying-apps-for-linux"
    have update-desktop-database && update-desktop-database "$APP_DIR" >/dev/null 2>&1
    ui_info "$TOOL_NAME is removed.\n\nYou can delete the downloaded AppImage file yourself."
    exit 0
}

main() {
    if [[ "${1:-}" == --version || "${1:-}" == -v ]]; then echo "$TOOL_NAME $TOOL_VERSION"; return 0; fi
    if (( EUID == 0 )); then ui_error "Please run $TOOL_NAME as your normal user, not as root."; return 1; fi
    trap 'pui_close' EXIT
    mkdir -p "$DATA"
    [[ -f "$LOG" ]] && (( $(stat -c%s "$LOG") > 5000000 )) && mv -f "$LOG" "$LOG.old"
    local command="${1:-menu}"; (( $# > 0 )) && shift
    if [[ "$command" == cricut ]]; then cricut_main "$@"; return; fi

    move_in || return 0
    case "$command" in
        menu)       integrate_tool; bg maybe_self_update
                    if [[ -n "${1:-}" ]]; then install_flow "$1"; else main_menu; fi ;;
        install)    integrate_tool; install_flow "${1:-}" ;;
        fusion)     integrate_tool; fusion_flow ;;
        launch)     launch_app "${1:-}" "${2:-}" ;;
        open-url)   open_url "${1:-}" "${2:-}" ;;
        settings)   app_page "${1:-}" ;;
        uninstall)  uninstall_flow "${1:-}" ;;
        report)     report_flow "${1:-}" ;;
        list)       cricut_installed && printf 'Cricut Design Space\tcricut\n'; installed_list ;;
        cricut://*) run_cricut launch "$command" ;;
        *)          if [[ -f "$command" ]]; then integrate_tool; install_flow "$command"
                    else sed -n '2,/^# =\{70,\}$/p' "$MAIN_FILE" | sed 's/^# \{0,1\}//' >&2; return 2; fi ;;
    esac
}

if [[ -z "${AAL_SOURCED:-}" ]]; then main "$@"; fi
