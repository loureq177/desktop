# shellcheck shell=sh
# tty1 is the graphical seat: getty logs in there on its own (see install.sh) and
# the login turns into the Hyprland session, whichever the login shell is.
# zz-: runs after the rest of profile.d so locale.sh has already set LANG.
if [ -z "${WAYLAND_DISPLAY:-}" ] && [ "${XDG_VTNR:-}" = 1 ] && [ "$(id -u)" -ne 0 ] && command -v start-hyprland >/dev/null 2>&1; then
    # Hyprland leaving shows this VT again: empty, with no cursor.
    printf '\033[?25l\033[2J\033[H'
    state_dir="${XDG_STATE_HOME:-$HOME/.local/state}"
    mkdir -p "$state_dir"
    _hl_log="$state_dir/hyprland-session.log"
    _hl_t0=$(date +%s 2>/dev/null || printf 0)
    _hl_rc=0
    start-hyprland >"$_hl_log" 2>&1 || _hl_rc=$?
    _hl_t1=$(date +%s 2>/dev/null || printf 0)
    # Break out of an instant autologin crash loop into a usable shell instead of flickering tty1.
    if [ "$_hl_rc" -ne 0 ] && [ $((_hl_t1 - _hl_t0)) -lt 5 ]; then
        printf '\033[?25hHyprland exited immediately (code %s). See %s\n' "$_hl_rc" "$_hl_log" >&2
        unset _hl_log _hl_t0 _hl_t1 _hl_rc
    else
        exit "$_hl_rc"
    fi
fi
