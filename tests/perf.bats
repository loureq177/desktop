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

@test "hal CLI and MCP JSON-RPC dispatch stay under 20 ms" {
    run python3 -B - "$REPO" <<'EOF'
import contextlib
import importlib.machinery
import importlib.util
import io
import json
import statistics
import sys
import time
from pathlib import Path
from unittest import mock

repo = Path(sys.argv[1]).resolve()
BUDGET_MS = 20.0

loader = importlib.machinery.SourceFileLoader("hal_perf", str(repo / "home/.local/bin/hal"))
spec = importlib.util.spec_from_loader("hal_perf", loader)
assert spec is not None
hal = importlib.util.module_from_spec(spec)
loader.exec_module(hal)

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

session_payload = "\n".join(json.dumps(m) for m in [
    {"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-03-26"}},
    {"jsonrpc": "2.0", "method": "notifications/initialized"},
    {"jsonrpc": "2.0", "id": 2, "method": "tools/list"},
    {"jsonrpc": "2.0", "id": 3, "method": "resources/list"},
    {"jsonrpc": "2.0", "id": 4, "method": "ping"},
    {"jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": {"name": "hal_window", "arguments": {"action": "list"}}},
    {"jsonrpc": "2.0", "id": 6, "method": "tools/call", "params": {"name": "hal_panel", "arguments": {"action": "status"}}},
    {"jsonrpc": "2.0", "id": 7, "method": "resources/read", "params": {"uri": "hal://state"}},
]).encode("utf-8") + b"\n"

with mock.patch.object(hal, "hypr_json", side_effect=fake_hypr_json), \
     mock.patch.object(hal, "qs_hal", return_value={"panel": "none"}):
    def run_mcp():
        fake_in = io.TextIOWrapper(io.BytesIO(session_payload), encoding="utf-8")
        out_raw = io.BytesIO()
        fake_out = io.TextIOWrapper(out_raw, encoding="utf-8")
        with mock.patch.object(hal.sys, "stdin", fake_in), mock.patch.object(hal.sys, "stdout", fake_out):
            hal.run_mcp_stdio()
        lines = [json.loads(ln) for ln in out_raw.getvalue().decode("utf-8").splitlines() if ln.strip()]
        assert len(lines) == 7, f"expected 7 JSON-RPC replies, got {len(lines)}"
        assert lines[1]["result"]["tools"], "tools/list returned empty tools"

    def run_cli():
        for argv in (["--help"], ["state", "--json"], ["window", "list", "--json"], ["completions", "zsh"]):
            buf = io.StringIO()
            with contextlib.redirect_stdout(buf):
                rc = hal.main(argv)
            assert rc == 0, f"hal {argv} exited {rc}"

    mcp_ms = median_ms(run_mcp)
    cli_ms = median_ms(run_cli)
    assert mcp_ms < BUDGET_MS, f"MCP JSON-RPC stdio roundtrip took {mcp_ms:.2f}ms (>= {BUDGET_MS}ms)"
    assert cli_ms < BUDGET_MS, f"hal CLI dispatch took {cli_ms:.2f}ms (>= {BUDGET_MS}ms)"
EOF
    assert_status 0
}
