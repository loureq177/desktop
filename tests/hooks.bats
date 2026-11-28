#!/usr/bin/env bats
# The git hooks in .githooks accept the repo's commit messages and refuse the rest.

load helpers

msg() {
    printf '%s\n' "$@" >"$BATS_TEST_TMPDIR/msg"
    run "$REPO/.githooks/commit-msg" "$BATS_TEST_TMPDIR/msg"
}

@test "commit-msg accepts the repo's convention" {
    msg "sysupdate, sysclean: a step's line always one line"
    assert_status 0
    msg "hot corners: the panel opens on a dwell" "" "Why it waits." "# a comment git strips"
    assert_status 0
    msg "Merge branch 'main' of github.com:x/y"
    assert_status 0
}

@test "commit-msg refuses a subject without an area, too long or ending in a full stop" {
    msg "fixed ghostty focus bug on notification click"
    assert_status 1
    msg "Launcher: grid of tiles"
    assert_status 1
    msg "launcher: grid of whole tile rows, grouped search, no footer, a desc beside the name"
    assert_status 1
    msg "launcher: grid of tiles."
    assert_status 1
    msg "launcher: grid of tiles" "body without a blank line"
    assert_status 1
}

@test "commit-msg refuses AI attribution" {
    msg "bar: the clock" "" "Co-Authored-By: Claude Opus <noreply@anthropic.com>"
    assert_status 1
    msg "bar: the clock" "" "Claude-Session: https://claude.ai/code/session_x"
    assert_status 1
    msg "bar: the clock" "" "🤖 Generated with [Claude Code](https://claude.com/claude-code)"
    assert_status 1
}

@test "every commit since the hooks came in follows the convention" {
    # CI checks pushed commits; this catches a commit made with --no-verify.
    local first c bad=0
    first="$(git -C "$REPO" log --format=%H --diff-filter=A -- .githooks/commit-msg | tail -1)"
    [[ -n "$first" ]] || skip "the hook is not committed yet"
    while IFS= read -r c; do
        git -C "$REPO" log -1 --format=%B "$c" >"$BATS_TEST_TMPDIR/msg"
        "$REPO/.githooks/commit-msg" "$BATS_TEST_TMPDIR/msg" || { echo "in $c" >&2; bad=1; }
    done < <(git -C "$REPO" rev-list "$first~1..HEAD" 2>/dev/null || git -C "$REPO" rev-list HEAD)
    [[ "$bad" -eq 0 ]]
}
