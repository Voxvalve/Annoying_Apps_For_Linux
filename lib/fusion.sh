# shellcheck shell=bash disable=SC2034,SC2120,SC2119
# The guided setup for Autodesk Fusion. Loaded by annoying-apps.sh after windows.sh.

# ----------------------------------------------------------------------------
# Autodesk Fusion
#
# Fusion needs more than an installer run. The recipe follows what the
# community found out in 2026 (see README, Credits):
#  - Wine 12: older versions crash with DXVK soon after sign-in.
#  - DXVK, because Fusion's data panel and home page stay blank without it.
#  - The 3D view on Fusion's OpenGL driver (Direct3D can be tried in Graphics).
#  - Microsoft's WebView2, Visual C++ and a few older parts.
#  - Chromium's sandbox off for Fusion's built-in web pages: it can't work in Wine.
#  - Panels handed to the window manager (our patched window driver).
#  - A new "boot number" for every start: Fusion's sign-in keeps leftovers from
#    earlier runs and otherwise sometimes says "Unable to sign in".
#  - adskidmgr:// links from the browser handed back to Fusion, to finish signing in.
# ----------------------------------------------------------------------------
FUSION_URL="https://dl.appstreaming.autodesk.com/production/installers/Fusion%20Admin%20Install.exe"
WEBVIEW2_URL="https://go.microsoft.com/fwlink/?linkid=2124701"   # Microsoft's offline installer, 64-bit
FUSION_STALL="${AAL_FUSION_STALL:-900}"; FUSION_SETTLE="${AAL_FUSION_SETTLE:-180}"; FUSION_POLL="${AAL_FUSION_POLL:-5}"   # seconds

newest_file() { find "$PREFIX/drive_c" -name "$1" -type f -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -n1 | cut -d' ' -f2-; }
fusion_exe()  { newest_file Fusion360.exe; }      # (every Fusion update gets a new folder)

is_windows_program() { [[ "$(head -c 2 "$1" 2>/dev/null)" == MZ ]]; }

fusion_registry() {
    local reg="$APP/fusion.reg"
    cat >"$reg" <<'EOF'
REGEDIT4

[HKEY_CURRENT_USER\Software\Wine\DllOverrides]
"adpclientservice.exe"=""
"AdCefWebBrowser.exe"="builtin"
"msvcp140"="native"
"mfc140u"="native"
"bcp47langs"=""

[HKEY_CURRENT_USER\Software\Wine\AppDefaults\Fusion360.exe\X11 Driver]
"ManagedPopupClass"="QWindowToolSaveBits"

EOF
    wine_env
    wine reg import "$(win_path "$reg")" && rm -f "$reg"
}

fusion_parts() {   # Microsoft's parts. The first two are essential; the others help with some features.
    local v
    pui_status "Fonts";               tricks corefonts || return 1
    pui_status "Visual C++ runtime";  tricks vcrun2022 || return 1
    for v in msxml6 msxml4 atmlib gdiplus winhttp dotnet452; do
        case "$v" in dotnet452) pui_status ".NET (this one takes a while)" ;; gdiplus) pui_status "Graphics library (large download)" ;; *) pui_status "$v" ;; esac
        tricks "$v" || log "Optional part $v didn't install; continuing"
    done
    tricks fontsmooth=rgb
    tricks win10
    return 0
}

fusion_webview() {
    local f="$DOWNLOADS/WebView2Setup.exe"
    [[ -f "$f" ]] && is_windows_program "$f" || download_file "$WEBVIEW2_URL" "$f" || return 1
    is_windows_program "$f" || { rm -f "$f"; return 1; }
    pui_status "Installing"
    wine_env
    timeout 900 wine "$f" /silent /install >>"$APP_LOG" 2>&1
    log "WebView2 RC=$?"
    stop_app            # its updater keeps running
    rm -f "$f"
    [[ -n "$(newest_file msedgewebview2.exe)" ]]
}

fusion_run_installer() {   # Autodesk's installer downloads about 3 GB and shows nothing: watch the folder grow
    local f="$1" limit="$2" pid mb last=0 grew quiet
    wine_env
    ( release_lock; exec wine "$f" --quiet ) </dev/null >>"$APP_LOG" 2>&1 &
    pid=$!; grew="$(date +%s)"
    while kill -0 "$pid" 2>/dev/null; do
        mb="$(du -sm "$PREFIX" 2>/dev/null | cut -f1)"; mb="${mb:-0}"
        (( mb != last )) && { last="$mb"; grew="$(date +%s)"; }
        pui_status "$((mb / 1024)).$((mb % 1024 * 10 / 1024)) GB of about 12 GB"
        quiet=$(( $(date +%s) - grew ))
        # The installer often stays open after it's done; it's done when Fusion is there and nothing changes any more
        if [[ -n "$(fusion_exe)" ]] && (( quiet >= FUSION_SETTLE )); then log "Fusion's installer has gone quiet: finished"; break; fi
        if (( quiet >= limit )); then log "Fusion's installer stopped making progress"; break; fi
        sleep "$FUSION_POLL"
    done
    stop_app
    wait "$pid" 2>/dev/null
    pui_status ""
}

fusion_programs() {   # the one entry Fusion gets, in winfiles.py's format
    local exe; exe="$(fusion_exe)"
    [[ -n "$exe" ]] && printf 'Autodesk Fusion\t%s\t\t%s\t%s,0\n' "$exe" "$(dirname "$exe")" "$exe"
}

fusion_flow() {   # guided setup; continues where it stopped if an earlier try didn't finish
    local id existing="" free steps=() s=0 f="$DOWNLOADS/FusionAdminInstall.exe" done_steps
    need_system_parts || return 0
    for id in $(app_ids); do
        app_select "$id"; [[ "$(conf_get recipe)" == fusion ]] && { existing="$id"; break; }
    done
    if [[ -n "$existing" && "$(conf_get status)" == ready ]]; then
        ui_question "<b>Autodesk Fusion is already installed.</b>" "Open it" "Settings" && { launch_app "$existing"; return; }
        app_page "$existing"; return
    fi
    mkdir -p "$APPS"
    free="$(df -Pm "$DATA" | awk 'NR == 2 {print $4}')"
    if (( ${free:-99999} < 20000 )); then
        ui_question "<b>There may not be enough disk space.</b>\n\nFusion needs about 20 GB while installing (12 GB afterwards), and $((free / 1024)) GB is free in your home folder." "Try anyway" "Cancel" || return 0
    fi
    ui_question "<b>Autodesk Fusion</b>\n\nThis downloads Fusion from Autodesk, and the Microsoft parts it needs, and sets everything up. It takes 20 to 60 minutes and about 5 GB of downloads. You can keep using the computer; small Windows windows may flash by.\n\nYou need your own Autodesk account. By continuing you accept Autodesk's and Microsoft's license terms for their software. Autodesk doesn't support Fusion on Linux." \
        "$([[ -n "$existing" ]] && echo "Continue setup" || echo Start)" "Cancel" || return 0

    take_lock
    if [[ -n "$existing" ]]; then app_select "$existing"; stop_app
    else app_new "Autodesk Fusion" fusion || { ui_error "Couldn't create a folder for it. Is the disk full?"; return 1; }; fi
    done_steps=" $(conf_get steps_done) "
    runtime_installed || steps+=("Downloading Wine, which runs Windows programs (one time, about 180 MB)")
    steps+=("Creating Fusion's own Windows environment" "Installing Microsoft parts (fonts, Visual C++, .NET: the longest step)"
            "Graphics: Direct3D through Vulkan" "Installing WebView2 (Fusion's sign-in and web pages)"
            "Downloading and installing Fusion" "Adding it to your app menu")
    pui_open "Installing Autodesk Fusion" "${steps[@]}"
    if ! runtime_installed; then pui_step "$s"; ensure_runtime; s=$((s + 1)); fi
    local again="\n\nStart the Fusion setup again to continue where it stopped, or save a help report."
    pui_step "$s"; s=$((s + 1))
    if [[ "$done_steps" != *" prefix "* ]]; then
        stop_app; rm -rf "${PREFIX:?}"
        pui_run create_prefix no-mono || fail "Creating the Windows environment didn't work.$again"
        done_steps+="prefix "; conf_set steps_done "$done_steps"
    fi
    pui_step "$s"; s=$((s + 1))
    if [[ "$done_steps" != *" parts "* ]]; then
        fusion_parts || fail "Microsoft's parts couldn't be installed. Is the internet connected?$again"
        pui_run fusion_registry || fail "Saving Fusion's settings didn't work.$again"
        done_steps+="parts "; conf_set steps_done "$done_steps"
    fi
    pui_step "$s"; s=$((s + 1))
    [[ "$(conf_get dxvk)" == on ]] || pui_run dxvk_on || fail "The graphics part (DXVK) couldn't be installed.$again"
    [[ -n "$(conf_get view3d)" ]] || conf_set view3d VirtualDeviceGLCore
    if [[ -z "$(conf_get gpu)" ]] && nvidia_hybrid; then conf_set gpu nvidia; fi
    pui_step "$s"; s=$((s + 1))
    if [[ "$done_steps" != *" webview "* ]]; then
        fusion_webview || fail "Microsoft WebView2 couldn't be installed.$again"
        done_steps+="webview "; conf_set steps_done "$done_steps"
    fi
    pui_step "$s"; s=$((s + 1))
    if [[ "$done_steps" != *" fusion "* ]]; then
        [[ -f "$f" ]] && is_windows_program "$f" || download_file "$FUSION_URL" "$f" || fail "Fusion couldn't be downloaded from Autodesk.$again"
        is_windows_program "$f" || { rm -f "$f"; fail "Autodesk's download wasn't an installer.$again"; }
        fusion_run_installer "$f" "$FUSION_STALL"
        fusion_run_installer "$f" "$((FUSION_STALL / 3))"        # a second, short run finishes what the first one left
        [[ -n "$(fusion_exe)" ]] || fail "Fusion's own installer didn't finish.$again"
        rm -f "$f"
        done_steps+="fusion "; conf_set steps_done "$done_steps"
    fi
    pui_step "$s"
    fusion_programs | prog_set
    conf_set status ready; conf_set installed "$(date +%F)"
    integrate_tool
    pui_close; release_lock
    if ui_question "<b>Autodesk Fusion is installed.</b>\n\nThe first time, Fusion opens a sign-in page in your web browser. Sign in there, and when the browser asks to open an <b>adskidmgr</b> link, allow it: that hands the sign-in back to Fusion.\n\nThe first start can take a few minutes.\n\nOpen Fusion now?" "Open it" "Close"; then
        launch_app "$APP_ID"
    fi
}

fusion_signin_flow() {   # Fusion's page: "Sign-in problems..."
    local choice u stamp f n=0
    choice="$(ui_list "<b>Problems signing in to Fusion</b>\n\nTry them in this order. Save your work first: Fusion closes.\n\n1. A full restart. When the browser part worked but Fusion then says <i>Sign in Failure</i>, this is usually enough.\n2. Forget the saved sign-in, and sign in again from the start." \
        "1. Restart Fusion completely" "2. Forget the saved sign-in and start over" "Back")" || return 1
    case "$choice" in
        1.*) stop_app ;;
        2.*) stop_app
             stamp="$(date +%Y%m%d-%H%M%S)"
             u="$PREFIX/drive_c/users/$USER/AppData/Local/Autodesk"
             for f in "$u/Identity Services" "$u/Web Services"; do   # kept next to it, not deleted
                 [[ -d "$f" ]] && mv "$f" "$f.old-$stamp" && n=$((n + 1))
             done
             log "Saved Fusion sign-in set aside ($n folders)" ;;
        *)   return 1 ;;
    esac
    launch_app "$APP_ID"
}

fusion_before_launch() {   # Fusion isn't running yet
    local exe view chromium="--no-sandbox"
    exe="$(fusion_exe)"
    if [[ -n "$exe" && "$exe" != "$P_EXE" ]]; then   # Fusion updated itself into a new folder
        fusion_programs | prog_set
        read_row "$(prog_list | head -n1)"
    fi
    if ! app_procs | cut -f2 | grep -qiE '^(Fusion360|streamer|FusionLauncher)\.exe$'; then
        stop_app       # leftovers of the last session keep Fusion from starting again
        [[ "$(conf_get wine)" == "$WINE_VERSION" ]] && install_wine_parts "$RUNTIME"
        wine_env
        # Without this, Fusion notices Wine and says "Unsupported OS" at every start
        local hide=Y core="$RUNTIME/lib/wine/x86_64-windows/ntdll.dll"
        [[ "$(conf_get hidewine)" == off ]] && hide=N
        if ! wine reg add 'HKCU\Software\Wine' /v HideWineExports /t REG_SZ /d "$hide" /f >>"$APP_LOG" 2>&1 && [[ -f "$core.original" ]]; then
            stop_app; wine_part_back "$core"
        fi
        wine reg add 'HKLM\System\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' \
            /v BootId /t REG_DWORD /d "$(date +%s)" /f >/dev/null 2>&1
    fi
    view="$(conf_get view3d)"
    py fusion-options "$PREFIX" "$USER" "${view:-VirtualDeviceGLCore}" >>"$LOG" 2>&1
    [[ "$(conf_get webgpu)" == off ]] && chromium+=" --disable-gpu --disable-gpu-compositing"
    export QTWEBENGINE_CHROMIUM_FLAGS="${QTWEBENGINE_CHROMIUM_FLAGS:-$chromium}"
    export QTWEBENGINE_DISABLE_SANDBOX=1 QT_QUICK_BACKEND="${QT_QUICK_BACKEND:-software}"
    export WINEDLLOVERRIDES="$WINEDLLOVERRIDES;d3dcompiler_47,d3dcompiler_43=n,b"   # Fusion brings its own shader compiler
    export DXVK_CONFIG="${DXVK_CONFIG:-dxgi.hideNvidiaGpu = False}"
}
