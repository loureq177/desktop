#!/usr/bin/env bats
# tasks.sh (sysupdate's and sysclean's steps) runs to the end under errexit, on a terminal and off.

load helpers

setup() {
    export TMPDIR="$BATS_TEST_TMPDIR/tmp"
    mkdir -p "$TMPDIR"
    # The repo's palette, so the coloured sweep is drawn too.
    export XDG_CONFIG_HOME="$REPO/home/.config"
    SCRIPT="$BATS_TEST_TMPDIR/steps.sh"
}

# steps BODY: a script like sysupdate's, BODY between the libraries and the end mark.
steps() {
    cat >"$SCRIPT" <<EOF
set -euo pipefail
source "$REPO/home/.local/lib/dotfiles/common.sh"
source "$REPO/home/.local/lib/dotfiles/tasks.sh"
$1
echo "END failed=\$TASKS_FAILED"
EOF
}

# The script off a terminal, as a timer runs it.
run_plain() {
    run bash "$SCRIPT"
}

# The script on an 80-column terminal, escapes taken out.
run_tty() {
    need script
    run script -qec "stty cols 80 rows 24; bash '$SCRIPT'" /dev/null
    output=$(sed -E 's/\x1b\[[0-9;?]*[A-Za-z]//g; s/\r//g' <<<"$output")
}

# Reached the end, no step lost its files, nothing left in TMPDIR.
assert_finished() {
    assert_status 0
    [[ "$output" == *"END failed=${1:-0}"* ]] || fail "the run ended early" "--- output:" "$output"
    [[ "$output" != *"No such file"* ]] || fail "a step outlived the run" "--- output:" "$output"
    [[ -z "$(ls -A "$TMPDIR")" ]] || fail "left behind: $(ls -A "$TMPDIR")"
}

# Summaries of every shape a step ends with, beside a step that is still running.
SHAPES='
short() { echo "✓ Up to date"; }
warn() { echo "⚠ 2 failed"; }
silent() { :; }
wrapped() { echo "16 updated, 142.16 MiB · at-spi2-core, fluidsynth, git-delta, hwloc, lib32-mesa, lib32-vulkan-mesa-implicit-layers, lib32-vulkan-radeon, libcue, libseccomp, mesa, opencode, openexr"; }
wrapped_plain() { echo "a long summary without details that has to be wrapped onto more than one line on an eighty column terminal"; }
long_status() { task_status "downloading a very long list of packages that does not fit on the line at all, really"; sleep 0.5; echo done; }
slow() { sleep 1; echo "✓ Done"; }
task "Short" short
task "Warn" warn
task "Silent" silent
task "Wrapped" wrapped
task "Wrapped plain" wrapped_plain
task "Long status" long_status
task "Slow" slow
run_tasks "Update"
'

@test "every summary shape finishes the run on a terminal" {
    steps "$SHAPES"
    run_tty
    assert_finished
    [[ "$output" == *"7 steps"* ]] || fail "no closing heading" "--- output:" "$output"
    local long
    long=$(awk 'length > 80' <<<"$output")
    [[ -z "$long" ]] || fail "a row ran past the edge" "--- lines:" "$long"
    [[ "$output" == *"fluidsynth, g…"* && "$output" != *"openexr"* ]] || fail "a long summary is not cut to one line" "--- output:" "$output"
}

@test "every summary shape finishes the run off a terminal" {
    steps "$SHAPES"
    run_plain
    assert_finished
    [[ "$output" == *"7 steps"* ]] || fail "no closing heading" "--- output:" "$output"
}

@test "a failed step is reported and the others still finish" {
    steps '
bad() { echo "something broke"; return 3; }
slow() { sleep 0.5; echo "✓ Done"; }
task "Bad" bad
task "Slow" slow
run_tasks "Update"'
    run_tty
    assert_finished 1
    [[ "$output" == *"Failed (exit 3): something broke"* ]] || fail "no failure line" "--- output:" "$output"
    [[ "$output" == *"✓ Slow"* ]] || fail "the other step did not finish" "--- output:" "$output"
}

@test "details, the log and the brief come after the section" {
    steps '
TASKS_LOG=$TMPDIR/../run.log
one() { task_detail "  first detail"; echo "written" >"$_TASK_LOG"; echo "✓ One"; }
task "One" one
run_tasks "Update"
printf "%s\t%s\n" "Packages" "16 · 142 MiB" "Short" "x" | tasks_brief "Summary"
tasks_brief "Empty" </dev/null'
    run_tty
    assert_finished
    [[ "$output" == *"first detail"* ]] || fail "no details" "--- output:" "$output"
    [[ "$output" == *"Summary"*"Packages"*"Short"* ]] || fail "no brief" "--- output:" "$output"
    [[ "$output" != *"Empty"* ]] || fail "a brief with no lines printed its heading" "--- output:" "$output"
    grep -q "^written$" "$BATS_TEST_TMPDIR/run.log" || fail "the step's log is not in TASKS_LOG"
}

@test "two runs in one script, as sysupdate does" {
    steps '
a() { echo "16 updated · one, two, three, four, five, six, seven, eight, nine, ten, eleven, twelve, thirteen"; }
task "A" a
run_tasks "First"
task "A" a
run_tasks "Second"'
    run_tty
    assert_finished
    [[ "$output" == *"First"*"Second"* ]] || fail "the second run did not draw" "--- output:" "$output"
}
