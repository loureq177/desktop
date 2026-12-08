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
