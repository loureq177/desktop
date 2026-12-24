# shellcheck shell=bash
# PipeWire null-sink and live-switchable desktop/microphone loopback helpers for record-screen.
# Source, don't execute.

MIC_WATCH_PID_FILE="$RUN_DIR/recording_mic_watch.pid"

unload_module_file() {
    local f=$1 mod
    [[ -f "$f" ]] || return 0
    mod=$(<"$f")
    rm -f "$f"
    [[ -z "$mod" ]] || pactl unload-module "$mod" 2>/dev/null || true
}

set_desktop_audio() {
    local on=$1 sink mod
    if [[ "$on" == on ]]; then
        [[ ! -f "$AUDIO_LOOP_FILE" ]] || return 0
        sink=$(pactl get-default-sink 2>/dev/null) || sink=""
        [[ -n "$sink" ]] || return 0
        if mod=$(pactl load-module module-loopback source="$sink.monitor" sink=record_mix latency_msec=20 2>/dev/null); then
            echo "$mod" >"$AUDIO_LOOP_FILE"
        fi
    else
        unload_module_file "$AUDIO_LOOP_FILE"
    fi
}

mic_load_loopback() {
    local source=$1 mod
    [[ -n "$source" ]] || return 1
    mic_unmute "$MIC_UNMUTED"
    if mod=$(pactl load-module module-loopback source="$source" sink=record_mix latency_msec=20 2>/dev/null); then
        echo "$mod" >"$MIC_LOOP_FILE"
        printf '%s\n' "$source" >"$MIC_SOURCE_FILE"
        return 0
    fi
    return 1
}

mic_watch_stop() {
    local pid=""
    [[ -f "$MIC_WATCH_PID_FILE" ]] && pid=$(<"$MIC_WATCH_PID_FILE")
    rm -f "$MIC_WATCH_PID_FILE"
    [[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true
}

# module-loopback pins its source when loaded, so a default-source change mid-recording
# only takes effect if the loopback is unloaded and loaded again on the new source.
mic_switch_source() {
    local source=$1 cur mod
    {
        flock -w 2 200 || return 0
        [[ -f "$MIC_LOOP_FILE" ]] || return 0
        cur=""
        [[ -f "$MIC_SOURCE_FILE" ]] && cur=$(<"$MIC_SOURCE_FILE")
        [[ -n "$source" && "$source" != "$cur" ]] || return 0
        mod=$(<"$MIC_LOOP_FILE")
        rm -f "$MIC_LOOP_FILE" "$MIC_SOURCE_FILE"
        [[ -z "$mod" ]] || pactl unload-module "$mod" 2>/dev/null || true
        mic_load_loopback "$source" || true
    } 200>"$RUN_DIR/record_ctrl.lock"
}

mic_watch_loop() {
    local source
    # Only the mic loopback's lifetime matters: set_mic_audio on also runs before
    # wf-recorder starts, so recorder_running is still false here at that point.
    while [[ -f "$MIC_LOOP_FILE" ]]; do
        source=$(pactl get-default-source 2>/dev/null) || source=""
        [[ -n "$source" ]] && mic_switch_source "$source"
        sleep 0.5
    done
}

mic_watch_start() {
    local pid=""
    [[ -f "$MIC_WATCH_PID_FILE" ]] && pid=$(<"$MIC_WATCH_PID_FILE")
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null && return 0
    (
        exec 200>&-
        mic_watch_loop
    ) >/dev/null 2>&1 &
    echo "$!" >"$MIC_WATCH_PID_FILE"
    disown
}

set_mic_audio() {
    local on=$1 source
    if [[ "$on" == on ]]; then
        if [[ -f "$MIC_LOOP_FILE" ]]; then
            mic_watch_start
            return 0
        fi
        source=$(pactl get-default-source 2>/dev/null) || source=""
        [[ -n "$source" ]] || return 0
        mic_load_loopback "$source" || return 0
        mic_watch_start
    else
        mic_watch_stop
        unload_module_file "$MIC_LOOP_FILE"
        rm -f "$MIC_SOURCE_FILE"
        mic_restore "$MIC_UNMUTED"
    fi
}

# Create the dedicated null sink and attach requested audio/mic loopbacks.
# Usage: setup_audio_mix <true|false> <true|false> [--wait]
setup_audio_mix() {
    local audio=$1 mic=$2 wait_monitor=${3:-} mod
    mod=$(pactl load-module module-null-sink sink_name=record_mix sink_properties=device.description=record_mix 2>/dev/null) || return 1
    echo "$mod" >"$MIX_MODULE_FILE"
    [[ "$audio" == true ]] && set_desktop_audio on
    [[ "$mic" == true ]] && set_mic_audio on
    if [[ "$wait_monitor" == "--wait" ]]; then
        for _ in $(seq 1 20); do
            grep -q 'record_mix\.monitor' < <(pactl list short sources 2>/dev/null) && break
            sleep 0.05
        done
    fi
}
