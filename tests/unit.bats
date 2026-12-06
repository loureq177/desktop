#!/usr/bin/env bats
# Unit and regression tests for JS modules, Python tools, and shell scripts.

load helpers

@test "quickshell JS modules pass unit tests" {
    need node
    run node "$BATS_TEST_DIRNAME/tools/unit_js.mjs" "$REPO"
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
