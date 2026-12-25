pragma Singleton
import Quickshell
import Quickshell.Hyprland
import QtQuick
import "widgets"
import "SettingsModel.js" as SettingsModel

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

	// Hyprland reads its config again; then `done`.
	// One asked for meanwhile runs after, so it reads what was written since.
	function reload(done): void {
		if (done)
			afterReload = afterReload.concat([done]);
		reloader.run();
	}

	// A Lua string literal.
	function quote(text: string): string {
		return SettingsModel.quote(text);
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

	// One workspace along the monitor's own row; dir is "left" or "right".
	function stepWorkspace(dir: string, monitor): void {
		var arg = monitor ? ", " + quote(monitor) : "";
		dispatch("function() require(\"hyprland.workspaces\").step(" + quote(dir) + arg + ") end");
	}

	function toggleSpecial(name: string, monitor): void {
		var arg = monitor ? ", " + quote(monitor) : "";
		dispatch("function() require(\"hyprland.specials\").toggle(" + quote(name) + arg + ") end");
	}

	function showSpecial(name: string): void {
		dispatch("function() require(\"hyprland.specials\").show(" + quote(name) + ") end");
	}

	function focusWorkspace(id: int): void {
		dispatch("hl.dsp.focus({ workspace = " + id + " })");
	}

	// The window of an app, by its class (any case), preferring one whose title matches `titleHint`.
	function focusApp(appClass: string, titleHint): void {
		dispatch("function() require(\"hyprland.util\").focus_app(" + quote(appClass) + ", " + quote(titleHint || "") + ") end");
	}

	// The window owned by `pid`, preferring one whose title matches `titleHint`.
	function focusPid(pid: string, titleHint): void {
		dispatch("function() require(\"hyprland.util\").focus_pid(" + quote(pid) + ", " + quote(titleHint || "") + ") end");
	}

	// Moving the cursor to where it already is hands the pointer to whatever lies under it.
	// follow_mouse 2 for that moment: the keyboard stays, a pointer at rest has chosen nothing.
	function refreshPointer(): void {
		dispatch("function() require(\"hyprland.util\").refresh_pointer() end");
	}

	function setBarPosition(pos: string): void {
		dispatch("function() require(\"hyprland.util\").set_bar_position(" + quote(pos) + ") end");
	}

	// The keyboard to window `address` as soon as no panel holds it.
	function focusWhenFree(address: string): void {
		dispatch("function() require(\"hyprland.util\").focus_when_free(" + quote(address) + ") end");
	}

	// Closes the windows of special `name`, which removes it.
	function closeSpecial(name: string): void {
		dispatch("function() require(\"hyprland.util\").close_special(" + quote(name) + ") end");
	}

	function dpmsOff(): void {
		dispatch('hl.dsp.dpms({ action = "off" })');
	}

	// Wakes displays through workspaces.lua so a closed laptop lid stays off and docks wake one-by-one.
	function wakeDisplays(): void {
		dispatch('function() require("hyprland.workspaces").wake() end');
	}

	// Serialized Lua dispatch returning Hyprland's stdout ("ok" or error) to `done(said)`.
	readonly property alias evalBusy: evalProc.busy

	function evalLua(lua: string, done): void {
		evalProc.run(["hyprctl", "dispatch", "function() " + lua + " end"], {
			done: done ? (code, out) => done(out.trim()) : null,
		});
	}

	CommandRunner {
		id: evalProc
		mode: "queue"
	}

	// SUPER + SHIFT + Q: first press arms & emits killPrompt(name), second press kills the process.
	signal killPrompt(string appName)
	signal killCleared()
	signal monitorsChanged()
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
	function askWorkspaces(): void {
		workspacesAsk.restart();
	}

	Component.onCompleted: workspacesList.run()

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
			if (["monitoradded", "monitoraddedv2", "monitorremoved", "monitorremovedv2"].includes(ev.name)) {
				Hyprland.refreshMonitors();
				root.monitorsChanged();
			}
		}
	}

	Timer {
		id: workspacesAsk
		interval: 10
		onTriggered: workspacesList.run()
	}

	CommandRunner {
		id: workspacesList
		// The workspaces, then the windows, each as one JSON array.
		command: ["hyprctl", "--batch", "-j", "workspaces; clients"]
		onFinished: (code, out) => {
			var parts = [];
			try {
				parts = out.split(/\n\s*\n/).filter(s => s.trim()).map(s => JSON.parse(s));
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

	CommandRunner {
		id: reloader
		command: ["hyprctl", "reload"]
		onSettled: {
			var done = root.afterReload;
			root.afterReload = [];
			done.forEach(f => f());
		}
	}
}
