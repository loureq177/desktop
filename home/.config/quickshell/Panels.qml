pragma Singleton
import Quickshell
import Quickshell.Hyprland
import QtQuick

// At most one panel on screen; a click outside, another bar module or a key that
// moves focus elsewhere puts it away.
Singleton {
	id: root

	// "launcher", "look", "power", "actions", "notifications", "weather", or "" with nothing open.
	readonly property var drawers: ["actions", "notifications", "weather"]
	property string active: ""
	// What it was opened on: the launcher's list, the page of Actions.
	property string mode: ""
	// Optional structured route payload ({ section, edit, back }) for the open panel.
	property var params: ({})
	// Return route ({ panel, mode, params }) popped by goBack().
	property var returnTo: null
	// Panel windows on screen, closing ones too (StandbyWindow).
	property int windowsShown: 0
	// The screen the OSD is up on: it takes the middle of that bar.
	property string osdScreen: ""
	// The screen whose bar is back over a fullscreen window (hyprland/binds.lua), until left.
	property string peekScreen: ""
	// Single shared 1 Hz wall clock for all bars and time displays (instead of one per monitor).
	property date now: new Date()

	Timer {
		interval: 1000
		running: true
		repeat: true
		onTriggered: root.now = new Date()
	}

	// Where the panels, the OSD and the toasts show: the focused monitor.
	readonly property var screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0] ?? null

	// Also emitted for the panel already open, when it is opened on a new mode.
	signal opened(string name, string mode, var params)

	function open(name: string, newMode, opts): void {
		var p = opts ?? ({});
		root.mode = newMode || "";
		root.params = p;
		root.returnTo = p.back ?? null;
		root.active = name;
		root.opened(name, root.mode, root.params);
	}

	function goBack(): bool {
		if (!root.returnTo)
			return false;
		var dest = root.returnTo;
		root.returnTo = null;
		root.open(dest.panel, dest.mode, dest.params);
		return true;
	}

	// Without a name, whatever is open. The arguments that may be left out are
	// untyped: a missing `string` argument arrives as "undefined".
	function close(name): void {
		if (!name || name === root.active) {
			root.active = "";
			root.returnTo = null;
		}
	}

	function toggle(name: string, newMode): void {
		if (root.active === name && (!newMode || newMode === root.mode))
			root.close();
		else
			root.open(name, newMode);
	}

	// The window Hyprland last reported focused. A layer taking the keyboard
	// reports none, which is not a move elsewhere.
	property string focusedWindow: ""

	Connections {
		target: Hyprland
		function onRawEvent(ev) {
			if (ev.name === "activewindowv2") {
				var addr = String(ev.data ?? "");
				if (addr === "" || addr === ",")
					return;
				var moved = root.focusedWindow !== "" && addr !== root.focusedWindow;
				root.focusedWindow = addr;
				if (moved)
					root.close();
			} else if (ev.name === "workspacev2" || ev.name === "activespecial" || ev.name === "focusedmon") {
				root.close();
			} else if (ev.name === "openwindow" && root.active !== "") {
				// Hyprland withholds the focus from a window opened under a panel: the panel goes, the window gets it.
				var parts = String(ev.data ?? "").split(",");
				var ws = parts[1] ?? "";
				var shown = Hyprland.monitors.values.some(m => m.activeWorkspace?.name === ws)
					|| Object.values(Hypr.activeSpecials).includes(ws);
				if (!shown)
					return;
				root.close();
				Hypr.focusWhenFree("0x" + parts[0]);
			}
		}
	}

	// What Hyprland's binds press (hl.dsp.global): `qs ipc` would start a process each time, 45 ms.
	Variants {
		model: ["launcher-apps", "launcher-settings", "launcher-emoji", "launcher-clipboard", "launcher-keys", "power", "actions", "weather", "notifications", "bar-peek"]

		GlobalShortcut {
			required property string modelData
			appid: "shell"
			name: modelData
			onPressed: {
				if (modelData === "bar-peek")
					root.peekScreen = Hyprland.focusedMonitor?.name ?? "";
				else
					root.toggle(...modelData.split("-"));
			}
		}
	}
}
