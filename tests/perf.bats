#!/usr/bin/env bats
# Latency budget checks for what hal promises to feel snappy (< 20 ms):
#   - Hyprland Lua config load + multi-monitor navigation dispatch
#   - Launcher Search.js loading & scoring this repo's files, realistic apps, and emojis
#   - hal CLI & MCP JSON-RPC protocol + dispatch (in-process)

load helpers

@test "hyprland Lua config load and navigation dispatch stay under 20 ms" {
    need lua
    export HOME="$BATS_TEST_TMPDIR/home"
    export XDG_CONFIG_HOME="$HOME/.config"
    mkdir -p "$HOME/.config/hypr" "$BATS_TEST_TMPDIR/run"
    run env XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run" lua "$BATS_TEST_DIRNAME/tools/hypr_check.lua" "$REPO" --bench 20
    assert_status 0
}

@test "launcher Search.js opens this repo and scores files, apps, and emojis under 20 ms" {
    need node
    run node - "$REPO" <<'EOF'
const assert = require("node:assert/strict");
const cp = require("node:child_process");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repo = path.resolve(process.argv[2]);
const qs = path.join(repo, "home/.config/quickshell");
const BUDGET_MS = 20;

// 1. Load Search.js + emojis.json from disk and compile the module.
const tLoad0 = performance.now();
const src = fs.readFileSync(path.join(qs, "Search.js"), "utf8").replace(/^\.pragma .*$/m, "");
const Search = vm.createContext({ Math, Date, JSON, String, Number, Array, Object, RegExp, parseFloat, isNaN, isFinite });
vm.runInContext(src, Search, { filename: "Search.js" });
const emojis = JSON.parse(fs.readFileSync(path.join(qs, "emojis.json"), "utf8"));
const loadMs = performance.now() - tLoad0;
assert.ok(loadMs < BUDGET_MS, `Search.js + emojis.json load took ${loadMs.toFixed(2)}ms (>= ${BUDGET_MS}ms)`);

// Open this repo's real tracked files plus .files-style dotfile paths as the realistic file corpus.
const repoFiles = cp.execFileSync("git", ["-C", repo, "ls-files"], { encoding: "utf8" }).trim().split("\n");
const dotfilePaths = [
	".config/zsh/shared.zsh", ".config/zsh/shared-env.zsh", ".config/nvim/init.lua",
	".config/ghostty/config", ".config/yazi/yazi.toml", ".config/git/config",
];
const fileCorpus = repoFiles.concat(dotfilePaths);
assert.ok(fileCorpus.length > 100, `expected >100 repo files, got ${fileCorpus.length}`);

const apps = [
	{ name: "Ghostty", genericName: "Terminal Emulator", keywords: ["shell", "zsh", "console"], id: "com.mitchellh.ghostty.desktop", comment: "Fast GPU terminal" },
	{ name: "Ardia", genericName: "Web Browser", keywords: ["internet", "web"], id: "ardia.desktop", comment: "Browser" },
	{ name: "Neovim", genericName: "Text Editor", keywords: ["vim", "code", "dev"], id: "nvim.desktop", comment: "Modal editor" },
	{ name: "Yazi", genericName: "File Manager", keywords: ["files", "terminal"], id: "yazi.desktop", comment: "Blazing fast file manager" },
];
for (let i = apps.length; i < 120; i++) {
	apps.push({ name: `Utility ${i}`, genericName: "Desktop Tool", keywords: ["app", `tool${i}`], id: `util-${i}.desktop`, comment: `Helper ${i}` });
}
const items = [
	{ label: "Sound", subtitle: "Volume, devices and media", keywords: "audio speaker mic" },
	{ label: "Focus", subtitle: "Hold notifications and dim windows", keywords: "dnd quiet" },
	{ label: "Settings", subtitle: "Displays, theme, keyboard and apps", keywords: "preferences look" },
	{ label: "Weather", subtitle: "Local forecast", keywords: "rain temp" },
];

const medianMs = (fn, runs = 5) => {
	fn(); // Warm one call to avoid one-time V8 JIT noise.
	const times = [];
	for (let i = 0; i < runs; i++) {
		const t0 = performance.now();
		fn();
		times.push(performance.now() - t0);
	}
	times.sort((a, b) => a - b);
	return times[Math.floor(times.length / 2)];
};

let fileHits = [];
const filesMs = medianMs(() => { fileHits = Search.rank(fileCorpus, (f) => Search.fieldScore(f, "workspaces")); });
assert.ok(fileHits.length >= 1 && fileHits[0].includes("workspaces.lua"), `unexpected file hit: ${fileHits[0]}`);
assert.ok(filesMs < BUDGET_MS, `repo file search (${fileCorpus.length} files) took ${filesMs.toFixed(2)}ms (>= ${BUDGET_MS}ms)`);

let appHits = [], itemHits = [];
const appsMs = medianMs(() => {
	appHits = Search.rank(apps, (a) => Search.appScore(a, "ghost"));
	itemHits = Search.rank(items, (it) => Search.itemScore(it, "sound"));
});
assert.equal(appHits[0]?.name, "Ghostty");
assert.equal(itemHits[0]?.label, "Sound");
assert.ok(appsMs < BUDGET_MS, `app + item search (${apps.length} apps) took ${appsMs.toFixed(2)}ms (>= ${BUDGET_MS}ms)`);

let emojiHits = [];
const emojiMs = medianMs(() => { emojiHits = Search.rank(emojis, (e) => Search.emojiScore(e.k, "smile")); });
assert.ok(emojiHits.length >= 10, `expected >=10 smile emoji hits, got ${emojiHits.length}`);
assert.ok(emojiMs < BUDGET_MS, `emoji search (${emojis.length} entries) took ${emojiMs.toFixed(2)}ms (>= ${BUDGET_MS}ms)`);
EOF
    assert_status 0
}

@test "hal CLI and MCP dispatch stay under 20 ms" {
    run python3 -B - "$REPO" <<'EOF'
import contextlib
import io
import statistics
import sys
import time
from pathlib import Path
from unittest import mock

repo = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(repo / "home/.local/lib"))
BUDGET_MS = 20.0

from hal import cli, ipc

def fake_hypr_json(cmd, **_kw):
    if cmd == "monitors":
        return [{"name": "eDP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0, "focused": True, "dpmsStatus": True, "activeWorkspace": {"name": "1"}}]
    if cmd == "workspaces":
        return [{"id": 1, "name": "1", "monitor": "eDP-1", "windows": 1, "hasfullscreen": False}]
    if cmd == "activewindow":
        return {"address": "0x1", "class": "com.mitchellh.ghostty", "title": "hal", "workspace": {"name": "1"}, "floating": False, "fullscreen": 0}
    return [{"address": "0x1", "class": "com.mitchellh.ghostty", "title": "hal", "workspace": {"name": "1"}}]

def median_ms(fn, runs=5):
    fn()
    times = []
    for _ in range(runs):
        t0 = time.perf_counter()
        fn()
        times.append((time.perf_counter() - t0) * 1000.0)
    return statistics.median(times)

with mock.patch.object(ipc, "hypr_json", side_effect=fake_hypr_json), \
     mock.patch.object(ipc, "qs_hal", return_value={"panel": "none"}):
    def run_cli():
        for argv in (["--help"], ["state", "--json"], ["window", "list", "--json"], ["completions", "zsh"]):
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = cli.main(argv)
            assert rc == 0, f"hal {argv} exited {rc}"

    cli_ms = median_ms(run_cli)
    assert cli_ms < BUDGET_MS, f"hal CLI dispatch took {cli_ms:.2f}ms (>= {BUDGET_MS}ms)"
EOF
    assert_status 0

    local mcp_py="${HAL_MCP_PYTHON:-${XDG_DATA_HOME:-$HOME/.local/share}/hal/mcp-venv/bin/python}"
    if [[ -x "$mcp_py" ]]; then
        run "$mcp_py" -B - "$REPO" <<'EOF'
import asyncio, statistics, sys, time
from pathlib import Path
from unittest import mock

repo = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(repo / "home/.local/lib"))
BUDGET_MS = 20.0

from hal import ipc, mcp_server

def fake_hypr_json(cmd, **_kw):
    if cmd == "monitors":
        return [{"name": "eDP-1", "x": 0, "y": 0, "width": 1920, "height": 1080, "scale": 1, "transform": 0, "focused": True, "dpmsStatus": True, "activeWorkspace": {"name": "1"}}]
    if cmd == "workspaces":
        return [{"id": 1, "name": "1", "monitor": "eDP-1", "windows": 1, "hasfullscreen": False}]
    if cmd == "activewindow":
        return {"address": "0x1", "class": "com.mitchellh.ghostty", "title": "hal", "workspace": {"name": "1"}, "floating": False, "fullscreen": 0}
    return [{"address": "0x1", "class": "com.mitchellh.ghostty", "title": "hal", "workspace": {"name": "1"}}]

srv = mcp_server.create_server()

async def bench():
    with mock.patch.object(ipc, "hypr_json", side_effect=fake_hypr_json), \
         mock.patch.object(ipc, "qs_hal", return_value={"panel": "none"}):
        async def once():
            tools = await srv.list_tools()
            assert len(tools) == 11
            await srv.call_tool("hal_window", {"action": "list"})
            await srv.call_tool("hal_panel", {"action": "status"})
            await srv.read_resource("hal://state")
        await once()
        times = []
        for _ in range(5):
            t0 = time.perf_counter()
            await once()
            times.append((time.perf_counter() - t0) * 1000.0)
        med = statistics.median(times)
        assert med < BUDGET_MS, f"FastMCP dispatch took {med:.2f}ms (>= {BUDGET_MS}ms)"

asyncio.run(bench())
EOF
        assert_status 0
    fi
}
