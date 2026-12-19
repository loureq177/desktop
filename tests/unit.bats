#!/usr/bin/env bats
# Unit and regression tests for JS modules, Python tools, and shell scripts.

load helpers

@test "quickshell JS modules pass unit tests" {
    need node
    run node "$BATS_TEST_DIRNAME/tools/unit_js.mjs" "$REPO"
    assert_status 0
}

@test "SettingsModel generated settings.lua and displays.lua load cleanly in Lua" {
    need node
    need lua
    local out_dir="$BATS_TEST_TMPDIR/lua-rt"
    mkdir -p "$out_dir"
    run node -e '
        const fs = require("fs"), vm = require("vm");
        const src = fs.readFileSync(process.argv[1], "utf8").replace(/^\.pragma .*$/m, "");
        const ctx = vm.createContext({ Math, Date, JSON, String, Number, Array, Object, RegExp, parseFloat, isNaN, isFinite });
        vm.runInContext(src, ctx);
        fs.writeFileSync(process.argv[2] + "/settings.lua", ctx.formatTable("-- test\n", {
            "general:layout": "\"dwindle\"", "input:sensitivity": "-0.5", "misc:vrr": "1",
        }, true));
        fs.writeFileSync(process.argv[2] + "/displays.lua", ctx.formatTable("-- test\n", {
            "desc:LG \"Ultra\"": { mode: "2560x1440@144.00", scale: 1.25, vrr: 2 },
            "eDP-1": { mode: "1920x1080@60.00", scale: 1, transform: 0 },
        }, false));
    ' "$REPO/home/.config/quickshell/SettingsModel.js" "$out_dir"
    assert_status 0
    OUT_DIR="$out_dir" run lua -e '
        local dir = os.getenv("OUT_DIR")
        local s = dofile(dir .. "/settings.lua")
        assert(s["general:layout"] == "dwindle" and s["input:sensitivity"] == -0.5 and s["misc:vrr"] == 1)
        local d = dofile(dir .. "/displays.lua")
        assert(d["desc:LG \"Ultra\""].scale == 1.25 and d["desc:LG \"Ultra\""].vrr == 2)
        assert(d["eDP-1"].mode == "1920x1080@60.00" and d["eDP-1"].transform == 0)
    '
    assert_status 0
}

@test "python tools and libraries pass unit tests" {
    run python3 -B -m unittest "$BATS_TEST_DIRNAME/tools/unit_py.py"
    assert_status 0
}

@test "wallpaper list finds stowed symlink wallpapers when user folder is missing" {
    need stow
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME"
    (cd "$REPO" && stow --target "$HOME" home)
    run "$HOME/.local/bin/wallpaper" list
    assert_status 0
    [[ "$output" == *"hyprland.webp"* ]] || fail "wallpaper list missed stowed default wallpaper:" "$output"

    export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
    run "$HOME/.local/bin/wallpaper" set hyprland
    assert_status 0
    [[ "$(cat "$XDG_CACHE_HOME/wallpaper/current")" == *"hyprland.webp" ]] || fail "wallpaper set stem did not resolve hyprland.webp"
}

@test "wallpaper thumbs emits path-thumb pairs and caches thumbnails when ffmpeg is available" {
    need stow
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
    mkdir -p "$HOME"
    (cd "$REPO" && stow --target "$HOME" home)
    run "$HOME/.local/bin/wallpaper" thumbs
    assert_status 0
    [[ "$output" == *$'\t'* ]] || fail "wallpaper thumbs did not output tab-separated pairs:" "$output"
    if command -v ffmpeg >/dev/null 2>&1; then
        [[ "$output" == *"$XDG_CACHE_HOME/wallpaper/thumbs/"*".jpg"* ]] || fail "wallpaper thumbs did not cache JPEG thumbnails:" "$output"
    fi
}

@test "tasks.sh runs steps in parallel, records logs, prints details, and counts failures" {
    local log="$BATS_TEST_TMPDIR/tasks.log"
    run bash -c '
        set -euo pipefail
        source "$1/home/.local/lib/dotfiles/common.sh"
        TASKS_LOG="$2"
        source "$1/home/.local/lib/dotfiles/tasks.sh"
        step_ok() { task_status "Working"; task_detail "    pkg  1 → 2"; echo "noisy line"; echo "✓ 1 updated"; }
        step_warn() { echo "⚠ 2 orphans"; }
        step_fail() { echo "boom details"; return 7; }
        task "Alpha" step_ok
        task "Beta" step_warn
        task "Gamma" step_fail
        run_tasks "Testing"
        echo "FAILED=$TASKS_FAILED"
    ' _ "$REPO" "$log"
    assert_status 0
    [[ "$output" == *"✓ Alpha"* && "$output" == *"1 updated"* ]] || fail "missing ok row:" "$output"
    [[ "$output" == *"⚠ Beta"* && "$output" == *"2 orphans"* ]] || fail "missing warn row:" "$output"
    [[ "$output" == *"✗ Gamma"* && "$output" == *"Failed (exit 7)"* ]] || fail "missing fail row:" "$output"
    [[ "$output" == *"pkg  1 → 2"* ]] || fail "missing task_detail output:" "$output"
    [[ "$output" == *"FAILED=1"* ]] || fail "TASKS_FAILED not incremented:" "$output"
    grep -q "noisy line" "$log" || fail "full step output missing from TASKS_LOG"
}

@test "record-screen clamps camera shape proportionally and offsets top corners below the bar" {
    need jq
    local fakebin="$BATS_TEST_TMPDIR/bin"
    mkdir -p "$fakebin" "$BATS_TEST_TMPDIR/home/.local/lib/dotfiles" "$BATS_TEST_TMPDIR/cfg/ui" "$BATS_TEST_TMPDIR/cfg/quickshell"
    cp "$REPO/home/.local/lib/dotfiles/capture.sh" "$BATS_TEST_TMPDIR/home/.local/lib/dotfiles/capture.sh"
    cp "$REPO/home/.config/ui/ui.sh" "$BATS_TEST_TMPDIR/cfg/ui/ui.sh"
    cp "$REPO/home/.config/quickshell/ui.json" "$BATS_TEST_TMPDIR/cfg/quickshell/ui.json"
    printf '{"recordCamX":250,"recordCamY":750,"recordCamW":240,"recordCamH":240}\n' >"$BATS_TEST_TMPDIR/cfg/quickshell/prefs.json"

    cat >"$fakebin/hyprctl" <<'EOF'
#!/usr/bin/env bash
case "$1" in
monitors)
    echo '[{"x":0,"y":0,"width":1920,"height":1080,"scale":1,"transform":0,"focused":true,"activeWorkspace":{"id":1}}]'
    ;;
workspaces)
    echo "[{\"id\":1,\"hasfullscreen\":${FAKE_FS:-false}}]"
    ;;
esac
EOF
    chmod +x "$fakebin/hyprctl"

    run env PATH="$fakebin:$PATH" HOME="$BATS_TEST_TMPDIR/home" XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/cfg" XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run" \
        bash -c '
            set -euo pipefail
            source "$1/home/.local/bin/record-screen"
            echo "full=$(clamp_cam_size 260 260 1920 1046)"
            echo "small=$(clamp_cam_size 300 300 400 400)"
            echo "top_bar=$(region_safe_top "0,0 1920x1080")"
            echo "top_win=$(region_safe_top "0,34 1920x1046")"
            FAKE_FS=true
            export FAKE_FS
            echo "top_fs=$(region_safe_top "0,0 1920x1080")"
            CAM_X="" CAM_Y="" CAM_W="300" CAM_H="200"
            read_cam_prefs
            echo "prefs_override=$CAM_X $CAM_Y $CAM_W $CAM_H"
        ' _ "$REPO"
    assert_status 0
    [[ "$output" == *"full=260 260"* ]] || fail "unexpected full-screen clamp:" "$output"
    [[ "$output" == *"small=180 180"* ]] || fail "square aspect not preserved on small region:" "$output"
    [[ "$output" == *"top_bar=34"* ]] || fail "bar offset not applied to full monitor:" "$output"
    [[ "$output" == *"top_win=34"* ]] || fail "window below bar shifted unexpectedly:" "$output"
    [[ "$output" == *"top_fs=0"* ]] || fail "fullscreen workspace should not reserve bar:" "$output"
    [[ "$output" == *"prefs_override=250 750 300 200"* ]] || fail "read_cam_prefs failed or clobbered CLI size:" "$output"
}

@test "common.sh _file_link emits OSC 8 file URI on tty and plain label otherwise" {
    run bash -c '
        set -euo pipefail
        source "$1/home/.local/lib/dotfiles/common.sh"
        plain=$(_file_link "/tmp/my log.log" "~/my log.log")
        _C_NC=$'\''\033[0m'\''
        linked=$(_file_link "/tmp/my log.log" "~/my log.log")
        printf "plain=%s\nlinked=%q\n" "$plain" "$linked"
    ' _ "$REPO"
    assert_status 0
    [[ "$output" == *"plain=~/my log.log"* ]] || fail "unexpected plain label:" "$output"
    [[ "$output" == *"file:///tmp/my%20log.log"* ]] || fail "missing encoded OSC 8 URI:" "$output"
}
