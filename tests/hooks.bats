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
    msg "fixed focus bug on click"
    assert_status 1
    msg "Area: uppercase area"
    assert_status 1
    msg "area: this subject line is deliberately longer than seventy-two characters total"
    assert_status 1
    msg "area: ends with a period."
    assert_status 1
    msg "area: valid subject" "body without a blank line"
    assert_status 1
}

@test "commit-msg refuses AI attribution" {
    msg "bar: the clock" "" "Co-Authored-By: AI Bot <bot@example.com>"
    assert_status 1
    msg "bar: the clock" "" "Generated with AI Code"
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

@test "pre-commit isolates GIT_* env vars and guards against recursive commits in tests" {
    # Re-entrancy guard exits immediately without invoking tests/run.
    run env HAL_PRE_COMMIT_RUNNING=1 "$REPO/.githooks/pre-commit"
    assert_status 0

    # Running pre-commit on a repo whose tests/run creates and commits in a temp repo
    # must not leak GIT_DIR/GIT_INDEX_FILE/GIT_WORK_TREE or recurse into pre-commit.
    local outer="$BATS_TEST_TMPDIR/outer"
    mkdir -p "$outer/.githooks" "$outer/tests"
    cp "$REPO/.githooks/pre-commit" "$outer/.githooks/pre-commit"
    cat >"$outer/tests/run" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ -z "${GIT_DIR:-}" && -z "${GIT_INDEX_FILE:-}" && -z "${GIT_WORK_TREE:-}" ]] || {
    echo "leaked GIT env: GIT_DIR=${GIT_DIR:-} GIT_INDEX_FILE=${GIT_INDEX_FILE:-} GIT_WORK_TREE=${GIT_WORK_TREE:-}" >&2
    exit 1
}
# Staged repo git queries still work via the isolated stage .git.
[[ -n "$(git -C "$(dirname "$0")/.." ls-files)" ]]
# Committing inside an unrelated temp repo works without touching outer index or recursing.
inner="$(mktemp -d)"
trap 'rm -rf "$inner"' EXIT
git init -q --initial-branch=main "$inner"
git -C "$inner" config user.email "test@example.com"
git -C "$inner" config user.name "Test"
printf 'ok\n' >"$inner/f.txt"
git -C "$inner" add f.txt
git -C "$inner" commit -q -m "inner commit"
EOF
    chmod +x "$outer/.githooks/pre-commit" "$outer/tests/run"

    git init -q --initial-branch=main "$outer"
    git -C "$outer" config user.email "test@example.com"
    git -C "$outer" config user.name "Test"
    git -C "$outer" config core.hooksPath .githooks
    git -C "$outer" add -A
    run env -u HAL_PRE_COMMIT_RUNNING git -C "$outer" commit -q -m "hooks: initial"
    assert_status 0
    [[ "$(git -C "$outer" status --porcelain)" == "" ]] || fail "outer repo index was dirtied by inner test commit"
}
