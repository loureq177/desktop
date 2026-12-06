pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick

// What the shell asks of Hyprland: Lua dispatches, strings through quote(); apps
// start through Hyprland, with the session's environment.
Singleton {
	id: root

	// The special workspaces open now, by name: Quickshell gives all specials one id,
	// so Hyprland.workspaces cannot tell them apart.
	property var specials: []
	// Visible special workspace name per monitor (updated live from activespecial events).
	property var activeSpecials: ({})
	// The other workspaces, { id, monitor, hasFullscreen, tiled } by id.
	property var workspaces: []

	function visibleSpecialOn(screen): string {
		var name = screen?.name ?? "";
		var live = activeSpecials[name];
		var raw = live !== undefined ? live : (Hyprland.monitorFor(screen)?.lastIpcObject?.specialWorkspace?.name ?? "");
		return String(raw).replace(/^special:/, "");
	}

	// A fullscreen window on that screen's workspace, as far as is known yet.
	function fullscreenOn(screen): bool {
		// Quickshell's own id of the focused one is right, and at once.
		var id = Hyprland.monitorFor(screen)?.activeWorkspace?.id ?? -1;
		return workspaces.find(w => w.id === id)?.hasFullscreen ?? false;
	}

	// One tiled window alone on that screen's workspace, fullscreen or not: look.lua's fill_single rule.
	function loneOn(screen): bool {
		var id = Hyprland.monitorFor(screen)?.activeWorkspace?.id ?? -1;
		return (workspaces.find(w => w.id === id)?.tiled ?? 0) === 1;
	}

	// Called once the reload being run is done.
	property var afterReload: []
	property bool reloadAgain: false

	// Hyprland reads its config again; then `done`.
	// One asked for meanwhile runs after, so it reads what was written since.
	function reload(done): void {
		if (done)
			afterReload = afterReload.concat([done]);
		if (reloader.running)
			reloadAgain = true;
		else
			reloader.running = true;
	}

	// A Lua string literal.
	function quote(text: string): string {
		return '"' + text.replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"';
	}

	function dispatch(lua: string): void {
		Hyprland.dispatch(lua);
	}

	// argv as one line for sh.
	function shellLine(argv: var): string {
		return argv.map(a => "'" + String(a).replace(/'/g, "'\\''") + "'").join(" ");
	}

	// A command line as argv, run in `dir` when it is given. Untyped: a missing
	// `string` argument arrives as "undefined".
	function exec(argv: var, dir): void {
		var line = shellLine(argv);
		if (dir)
			line = "cd '" + String(dir).replace(/'/g, "'\\''") + "' && exec " + line;
		dispatch("hl.dsp.exec_cmd(" + quote(line) + ")");
	}

	// One workspace along the row; dir is "left" or "right".
	function stepWorkspace(dir: string): void {
		dispatch("function() require(\"hyprland.workspaces\").step(" + quote(dir) + ") end");
	}

	function toggleSpecial(name: string): void {
		dispatch("function() require(\"hyprland.specials\").toggle(" + quote(name) + ") end");
	}

	function showSpecial(name: string): void {
		dispatch("function() require(\"hyprland.specials\").show(" + quote(name) + ") end");
	}

	function focusWorkspace(id: int): void {
		dispatch("hl.dsp.focus({ workspace = " + id + " })");
	}

	// The window of an app, by its class (any case).
	function focusApp(appClass: string): void {
		var regex = "^(?i)" + appClass.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "$";
		dispatch("hl.dsp.focus({ window = " + quote("class:" + regex) + " })");
	}

	// Moving the cursor to where it already is hands the pointer to whatever lies under it.
	// follow_mouse 2 for that moment: the keyboard stays, a pointer at rest has chosen nothing.
	function refreshPointer(): void {
		dispatch("function() require(\"hyprland.util\").refresh_pointer() end");
	}

	// Closes the windows of special `name`, which removes it.
	function closeSpecial(name: string): void {
		dispatch("function() require(\"hyprland.util\").close_special(" + quote(name) + ") end");
	}

	// Serialized Lua dispatch returning Hyprland's stdout ("ok" or error) to `done(said)`.
	property var evalQueue: []

	function evalLua(lua: string, done): void {
		evalQueue.push({ lua: lua, done: done ?? null });
		pumpEval();
	}

	function pumpEval(): void {
		if (evalProc.running || evalQueue.length === 0)
			return;
		var next = evalQueue.shift();
		evalProc.done = next.done;
		evalProc.command = ["hyprctl", "dispatch", "function() " + next.lua + " end"];
		evalProc.running = true;
	}

	Process {
		id: evalProc
		property var done: null
		stdout: StdioCollector { id: evalOut }
		onExited: {
			var cb = evalProc.done;
			evalProc.done = null;
			if (cb)
				cb(evalOut.text.trim());
			if (root.evalQueue.length > 0)
				Qt.callLater(root.pumpEval);
		}
	}

	// SUPER + SHIFT + Q: first press arms & emits killPrompt(name), second press kills the process.
	signal killPrompt(string appName)
	signal killCleared()
	property string killArmed: ""
	Timer {
		id: killReset
		interval: 2500
		onTriggered: root.killArmed = ""
	}
	GlobalShortcut {
		appid: "shell"
		name: "kill-window"
		onPressed: {
			var w = Hyprland.activeToplevel;
			if (!w)
				return;
			if (root.killArmed === w.address && killReset.running) {
				root.killArmed = "";
				killReset.stop();
				root.killCleared();
				root.dispatch("hl.dsp.window.kill()");
				return;
			}
			var cls = w.wayland?.appId || w.lastIpcObject?.class || "";
			var name = (cls !== "" ? DesktopEntries.heuristicLookup(cls)?.name : "") || w.title || cls;
			root.killArmed = w.address;
			killReset.restart();
			root.killPrompt(name);
		}
	}

	// Asked again after each event that may change them: one made before the shell
	// listened (the hidden Gmail) would be missed otherwise.
	property bool workspacesPending: false

	function askWorkspaces(): void {
		if (workspacesList.running)
			workspacesPending = true;
		else
			workspacesAsk.restart();
	}

	Connections {
		target: Hyprland
		function onRawEvent(ev) {
			if (ev.name === "activespecial") {
				var parts = String(ev.data ?? "").split(",");
				var mon = parts.pop();
				if (mon) {
					var next = Object.assign({}, root.activeSpecials);
					next[mon] = parts.join(",");
					root.activeSpecials = next;
				}
			}
			if (["createworkspacev2", "destroyworkspacev2", "changeworkspaceid", "moveworkspacev2", "openwindow", "closewindow", "movewindowv2", "fullscreen", "changefloatingmode"].includes(ev.name))
				root.askWorkspaces();
			// At once on the focused workspace, so the bar slides with the window; the ask confirms it.
			if (ev.name === "fullscreen") {
				var id = Hyprland.focusedMonitor?.activeWorkspace?.id ?? -1;
				var on = ev.data === "1";
				if (root.workspaces.some(w => w.id === id && w.hasFullscreen !== on))
					root.workspaces = root.workspaces.map(w => w.id === id ? Object.assign({}, w, { hasFullscreen: on }) : w);
			}
			// Quickshell keeps the old id of the workspace on a monitor until it is asked again.
			if (ev.name === "changeworkspaceid") {
				Hyprland.refreshWorkspaces();
				Hyprland.refreshMonitors();
			}
		}
	}

	Timer {
		id: workspacesAsk
		interval: 10
		onTriggered: {
			if (workspacesList.running)
				root.workspacesPending = true;
			else
				workspacesList.running = true;
		}
	}

	Process {
		id: workspacesList
		running: true
		// The workspaces, then the windows, each as one JSON array.
		command: ["hyprctl", "--batch", "-j", "workspaces; clients"]
		onExited: {
			if (root.workspacesPending) {
				root.workspacesPending = false;
				workspacesAsk.restart();
			}
		}
		stdout: StdioCollector {
			onStreamFinished: {
				var parts = [];
				try {
					parts = this.text.split(/\n\s*\n/).filter(s => s.trim()).map(s => JSON.parse(s));
				} catch (e) {
					return;
				}
				var all = Array.isArray(parts[0]) ? parts[0] : [];
				var clients = Array.isArray(parts[1]) ? parts[1] : [];
				var tiled = {};
				for (const c of clients)
					if (c.mapped && !c.hidden && !c.floating && c.workspace)
						tiled[c.workspace.id] = (tiled[c.workspace.id] ?? 0) + 1;
				var special = w => String(w.name).startsWith("special:");
				var names = all.filter(special).map(w => w.name.slice(8));
				if (names.join("\n") !== root.specials.join("\n"))
					root.specials = names;
				var normal = all.filter(w => !special(w)).map(w => ({ id: w.id, monitor: w.monitor, hasFullscreen: w.hasfullscreen, tiled: tiled[w.id] ?? 0 })).sort((a, b) => a.id - b.id);
				if (JSON.stringify(normal) !== JSON.stringify(root.workspaces))
					root.workspaces = normal;
			}
		}
	}

	Process {
		id: reloader
		command: ["hyprctl", "reload"]
		onExited: {
			if (root.reloadAgain) {
				root.reloadAgain = false;
				running = true;
				return;
			}
			var done = root.afterReload;
			root.afterReload = [];
			done.forEach(f => f());
		}
	}
}
