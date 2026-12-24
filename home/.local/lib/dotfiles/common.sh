# shellcheck shell=bash
# What the repo's scripts share: status lines, quiet runs, colours on a terminal.

# The ui.toml palette (ui.sh, from apply-ui) where there is one, else the
# terminal's own colours.
_ui_rgb() { printf '\033[38;2;%d;%d;%dm' "0x${1:0:2}" "0x${1:2:2}" "0x${1:4:2}"; }
if [[ -t 1 ]]; then
    _ui_sh="${XDG_CONFIG_HOME:-$HOME/.config}/ui/ui.sh"
    # shellcheck source=/dev/null
    [[ -r "$_ui_sh" ]] && source "$_ui_sh"
    if [[ -n "${UI_ACCENT_BLUE:-}" ]]; then
        _C_BLUE=$(_ui_rgb "$UI_ACCENT_BLUE")
        _C_RED=$(_ui_rgb "$UI_CRITICAL")
        _C_YELLOW=$(_ui_rgb "${UI_WARNING:-d29922}") _C_DIM=$(_ui_rgb "$UI_TEXT_DIM")
    else
        _C_BLUE=$'\033[0;34m'
        _C_RED=$'\033[0;31m' _C_YELLOW=$'\033[0;33m' _C_DIM=$'\033[2m'
    fi
    _C_BOLD=$'\033[1m' _C_NC=$'\033[0m'
else
    _C_BLUE="" _C_YELLOW="" _C_RED="" _C_DIM="" _C_BOLD="" _C_NC=""
fi

# _ui_mix K N: the colour K/N of the way from the theme's blue to its purple.
_ui_mix() {
    local a=$UI_ACCENT_BLUE b=$UI_ACCENT_PURPLE i out=""
    for i in 0 2 4; do
        out+=";$((0x${a:i:2} + (0x${b:i:2} - 0x${a:i:2}) * $1 / $2))"
    done
    printf '\033[38;2%sm' "$out"
}

# TEXT running from the theme's blue into its purple, as a window's border does; plain
# blue without the palette or the terminal.
_gradient() {
    local LC_ALL=C.UTF-8 text=$1 n=${#1} i out=""
    if [[ -z "${UI_ACCENT_BLUE:-}" || -z "$_C_NC" ]] || ((n < 2)); then
        printf '%s%s%s' "$_C_BLUE" "$text" "$_C_NC"
        return
    fi
    for ((i = 0; i < n; i++)); do
        out+=$(_ui_mix "$i" $((n - 1)))${text:i:1}
    done
    printf '%s%s' "$out" "$_C_NC"
}

# A section's heading, then its lines under it.
_log_info() { printf '\n%s●%s %s%s%s\n' "$_C_BLUE" "$_C_NC" "$_C_BOLD" "$*" "$_C_NC"; }
_log_ok() { printf '  %s✓%s %s\n' "$_C_BLUE" "$_C_NC" "$*"; }
_log_warn() { printf '  %s⚠%s %s\n' "$_C_YELLOW" "$_C_NC" "$*"; }
_log_error() { printf '  %s✗%s %s\n' "$_C_RED" "$_C_NC" "$*" >&2; }

# Final gradient summary line (sysupdate, sysclean): what happened and how long it took.
_log_total() {
    printf '\n%s%s\n' "$_C_BOLD" "$(_gradient "✓ $1 · $2")"
}

# _file_link PATH [LABEL]: OSC 8 clickable file:// link on a tty, plain label otherwise.
_file_link() {
    local path=$1 label=${2:-$1}
    if [[ -n "$_C_NC" ]]; then
        printf '\033]8;;file://%s\033\\%s\033]8;;\033\\' "${path// /%20}" "$label"
    else
        printf '%s' "$label"
    fi
}

# _join SEP ITEM...: the items with SEP between them.
_join() {
    local sep=$1 out="" x
    shift
    for x in "$@"; do
        out+=${out:+$sep}$x
    done
    printf '%s' "$out"
}

# The names in a package list: one a line, blank lines and # comments skipped.
pkglist() { sed -e 's/\r$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$1" | grep -vE '^(#|$)' || true; }

# _elapsed START_US [END_US]: "0.4s", "12.3s", "2m 05s" between two locale-safe EPOCHREALTIME snapshots.
_elapsed() {
    local end=${2:-${EPOCHREALTIME/[.,]/}}
    local ds=$(((end - $1) / 100000))
    if ((ds < 600)); then
        printf '%d.%ds' $((ds / 10)) $((ds % 10))
    else
        printf '%dm %02ds' $((ds / 600)) $((ds / 10 % 60))
    fi
}

# run_if TOOL CMD...: runs CMD when TOOL is installed, output dropped, for two
# minutes at most.
run_if() {
    command -v "$1" >/dev/null 2>&1 || return 0
    local tool=$1 rc=0
    shift
    timeout 120 "$@" </dev/null >/dev/null 2>&1 || rc=$?
    [ "$rc" -ne 124 ] || echo "  (skipped $tool - timed out)"
}
