# shellcheck shell=bash
# Lightweight parallel task runner with theme-accent spinners for sysupdate and sysclean.
# Usage: task LABEL FN ...; run_tasks TITLE
# A step's last printed line is its summary (prefix ⚠ to warn); `task_status TEXT` updates
# its live status; `task_detail LINE...` prints indented details below after the batch finishes.

TASKS_DIR=$(mktemp -d "${TMPDIR:-/tmp}/tasks.XXXXXX")
TASKS_LOG=${TASKS_LOG:-}
TASKS_FAILED=0
_TASK_LABELS=()
_TASK_FUNCS=()
_TASK_PIDS=()
_TASK_TEXT=()
_TASK_KIND=()
_T_SPIN=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
_T_SWEEP=()
_T_CL=""
[[ -t 1 ]] && _T_CL=$'\e[2K'

_tasks_cleanup() { rm -rf -- "$TASKS_DIR"; }
trap _tasks_cleanup EXIT

task() {
    _TASK_LABELS+=("$1")
    _TASK_FUNCS+=("$2")
}

task_status() {
    printf '%s' "$1" >"$_TASK_STATUS.new" && mv -f -- "$_TASK_STATUS.new" "$_TASK_STATUS"
}

task_detail() {
    printf '%s\n' "$@" >>"$_TASK_DETAILS"
}

_tasks_sweep() {
    ((${#_T_SWEEP[@]} == 0)) || return 0
    if [[ -z "${UI_ACCENT_BLUE:-}" || -z "${UI_ACCENT_PURPLE:-}" ]]; then
        _T_SWEEP=("$_C_BLUE")
        return
    fi
    local k steps=10
    for ((k = 0; k <= steps; k++)); do _T_SWEEP+=("$(_ui_mix "$k" "$steps")"); done
    for ((k = steps - 1; k > 0; k--)); do _T_SWEEP+=("${_T_SWEEP[k]}"); done
}

_task_spawn() {
    local i=$1
    printf '%s' "${EPOCHREALTIME/[.,]/}" >"$TASKS_DIR/$i.start"
    (
        rc=0
        _TASK_STATUS=$TASKS_DIR/$i.status
        _TASK_DETAILS=$TASKS_DIR/$i.details
        "${_TASK_FUNCS[i]}" >"$TASKS_DIR/$i.out" 2>&1 </dev/null || rc=$?
        printf '%s' "${EPOCHREALTIME/[.,]/}" >"$TASKS_DIR/$i.end.tmp" && mv -f "$TASKS_DIR/$i.end.tmp" "$TASKS_DIR/$i.end"
        printf '%s\n' "$rc" >"$TASKS_DIR/$i.rc.tmp" && mv -f "$TASKS_DIR/$i.rc.tmp" "$TASKS_DIR/$i.rc"
    ) &
    _TASK_PIDS[i]=$!
}

_task_settle() {
    local i=$1 line rc
    line=$(sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\r//g' "$TASKS_DIR/$i.out" | awk 'NF { l = $0 } END { print l }')
    line=${line#"${line%%[![:space:]]*}"}
    _TASK_KIND[i]=ok
    case $line in
    "✓"*) line=${line#✓} ;;
    "⚠"*) line=${line#⚠}; _TASK_KIND[i]=warn ;;
    esac
    line=${line#"${line%%[![:space:]]*}"}
    rc=$(<"$TASKS_DIR/$i.rc")
    if [[ "$rc" != 0 ]]; then
        _TASK_KIND[i]=fail
        line="Failed (exit $rc)${line:+: $line}"
    fi
    _TASK_TEXT[i]=$line
}

_task_row() {
    local i=$1 frame=$2 width=$3 cols=$4 mark text="" start end ds elapsed color=""
    start=$(<"$TASKS_DIR/$i.start")
    end=$([[ -f "$TASKS_DIR/$i.end" ]] && cat "$TASKS_DIR/$i.end" || printf '%s' "${EPOCHREALTIME/[.,]/}")
    ds=$(((end - start) / 100000))
    if ((ds < 600)); then
        elapsed=$(printf '%d.%ds' $((ds / 10)) $((ds % 10)))
    else
        elapsed=$(printf '%dm %02ds' $((ds / 600)) $((ds / 10 % 60)))
    fi
    if [[ -z "${_TASK_KIND[i]:-}" ]]; then
        local off=$((frame + i * 3))
        mark="${_T_SWEEP[off % ${#_T_SWEEP[@]}]}${_T_SPIN[off % ${#_T_SPIN[@]}]}$_C_NC"
        [[ -f "$TASKS_DIR/$i.status" ]] && text=$(<"$TASKS_DIR/$i.status")
    else
        text=${_TASK_TEXT[i]}
        case ${_TASK_KIND[i]} in
        ok) mark="$_C_BLUE✓$_C_NC" ;;
        warn) mark="$_C_YELLOW⚠$_C_NC"; color=$_C_YELLOW ;;
        fail) mark="$_C_RED✗$_C_NC"; color=$_C_RED ;;
        esac
    fi
    local room=$((cols - width - 14))
    ((room >= 10)) || room=10
    ((${#text} <= room)) || text="${text:0:room-1}…"
    printf '%s  %s %-*s  %s%6s%s  %s%s%s\n' \
        "$_T_CL" "$mark" "$width" "${_TASK_LABELS[i]}" "$_C_DIM" "$elapsed" "$_C_NC" "$color" "$text" "$_C_NC"
}

_tasks_abort() {
    local p
    for p in "${_TASK_PIDS[@]}"; do
        pkill -P "$p" 2>/dev/null || true
        kill "$p" 2>/dev/null || true
    done
}

run_tasks() {
    local title=$1 n=${#_TASK_LABELS[@]} i started width=0 frame=0 finished cols=200
    ((n > 0)) || return 0
    started=${EPOCHREALTIME/[.,]/}
    for ((i = 0; i < n; i++)); do
        _task_spawn "$i"
        ((${#_TASK_LABELS[i]} > width)) && width=${#_TASK_LABELS[i]}
    done
    _tasks_sweep
    printf '\n'
    if [[ -t 1 ]]; then
        cols=$(tput cols 2>/dev/null || echo 80)
        printf '\e[?25l'
        trap 'printf "\e[?25h"; _tasks_abort; exit 130' INT TERM
        while :; do
            finished=0
            for ((i = 0; i < n; i++)); do
                if [[ -z "${_TASK_KIND[i]:-}" && ! -f "$TASKS_DIR/$i.rc" ]] && ! kill -0 "${_TASK_PIDS[i]}" 2>/dev/null; then
                    printf '137\n' >"$TASKS_DIR/$i.rc"
                fi
                [[ -z "${_TASK_KIND[i]:-}" && -f "$TASKS_DIR/$i.rc" ]] && _task_settle "$i"
                [[ -n "${_TASK_KIND[i]:-}" ]] && finished=$((finished + 1))
            done
            ((frame == 0)) || printf '\e[%dA' $((n + 1))
            if ((finished < n)); then
                printf '%s%s●%s %s%s%s  %s%d/%d%s\n' "$_T_CL" "${_T_SWEEP[frame % ${#_T_SWEEP[@]}]}" "$_C_NC" "$_C_BOLD" "$title" "$_C_NC" "$_C_DIM" "$finished" "$n" "$_C_NC"
            else
                printf '%s%s●%s %s%s%s  %s%d steps · %s%s\n' "$_T_CL" "$_C_BLUE" "$_C_NC" "$_C_BOLD" "$title" "$_C_NC" "$_C_DIM" "$n" "$(_elapsed "$started")" "$_C_NC"
            fi
            for ((i = 0; i < n; i++)); do _task_row "$i" "$frame" "$width" "$cols"; done
            ((finished == n)) && break
            frame=$((frame + 1))
            sleep 0.08
        done
        printf '\e[?25h'
        trap - INT TERM
    else
        wait "${_TASK_PIDS[@]}" 2>/dev/null || true
        for ((i = 0; i < n; i++)); do _task_settle "$i"; done
        printf '%s●%s %s%s%s  %s%d steps · %s%s\n' "$_C_BLUE" "$_C_NC" "$_C_BOLD" "$title" "$_C_NC" "$_C_DIM" "$n" "$(_elapsed "$started")" "$_C_NC"
        for ((i = 0; i < n; i++)); do _task_row "$i" 0 "$width" "$cols"; done
    fi
    wait "${_TASK_PIDS[@]}" 2>/dev/null || true

    local out
    for ((i = 0; i < n; i++)); do
        out=$(<"$TASKS_DIR/$i.out")
        if [[ -n "$TASKS_LOG" ]]; then
            {
                printf '== %s (exit %s)\n%s\n\n' "${_TASK_LABELS[i]}" "$(<"$TASKS_DIR/$i.rc")" "$out"
            } | sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/.*\r(.)/\1/; s/\r$//' >>"$TASKS_LOG"
        fi
        if [[ "${_TASK_KIND[i]}" == fail ]]; then
            TASKS_FAILED=$((TASKS_FAILED + 1))
            printf '\n  %s%s:%s\n' "$_C_RED" "${_TASK_LABELS[i]}" "$_C_NC"
            [[ -z "$out" ]] || tail -n 12 <<<"$out" | sed 's/^/    /'
        fi
    done
    if ((TASKS_FAILED > 0)) && [[ -n "$TASKS_LOG" ]]; then
        printf '    %sFull log: %s%s\n' "$_C_DIM" "${TASKS_LOG/#$HOME/\~}" "$_C_NC"
    fi
    for ((i = 0; i < n; i++)); do
        [[ -s "$TASKS_DIR/$i.details" ]] || continue
        _log_info "${_TASK_LABELS[i]}"
        cat -- "$TASKS_DIR/$i.details"
    done
    _TASK_LABELS=() _TASK_FUNCS=() _TASK_PIDS=() _TASK_TEXT=() _TASK_KIND=()
    rm -f -- "$TASKS_DIR"/*.{start,end,rc,out,status,details}
}
