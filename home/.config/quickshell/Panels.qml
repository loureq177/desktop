pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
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
	// Fullscreen terminal-style screensaver overlay across all monitors.
	property bool screensaver: false
	// True while the active lock took over seamlessly from an active screensaver.
	property bool lockFromScreensaver: false
	// Shared generative shader clock so multi-monitor surfaces and screensaver->lock handoff stay phase-locked.
	property real screensaverElapsed: 0
	// Instant Wayland ext-session-lock-v1 screen (LockScreen.qml).
	property bool locked: false
	property bool instantLock: false
	signal lockRefocus()
	signal relock(bool instant)

	onScreensaverChanged: {
		if (!screensaver && !locked)
			screensaverFadeTail.restart();
		else
			screensaverFadeTail.stop();
	}

	Timer {
		id: screensaverFadeTail
		interval: Theme.animFast + 50
	}

	// Single compositor vsync clock shared across all screensaver surfaces and screensaver-backed lock.
	FrameAnimation {
		running: root.screensaver || root.lockFromScreensaver || screensaverFadeTail.running
		onTriggered: root.screensaverElapsed += Math.min(frameTime, 0.05)
	}

	function startScreensaver(): void {
		if (root.locked)
			return;
		root.close();
		root.screensaver = true;
	}

	function lockScreen(instant): void {
		if (root.locked) {
			root.screensaver = false;
			root.close();
			root.relock(!!instant);
			return;
		}
		var fromScreensaver = root.screensaver;
		root.lockFromScreensaver = fromScreensaver && !instant;
		root.instantLock = !!instant || fromScreensaver;
		root.locked = true;
		root.screensaver = false;
		root.close();
	}
	// Adaptive shared wall clock: 1 Hz only while seconds or Focus countdown are active;
	// otherwise sleeps cleanly to the next whole minute (or scheduled night-light ramp).
	property date now: new Date()
	readonly property bool fastClock: Prefs.values.clockSeconds || Modes.focusUntil > 0

	function scheduleClock(): void {
		var t = new Date();
		root.now = t;
		if (root.fastClock) {
			clockTimer.interval = Math.max(50, 1000 - t.getMilliseconds());
		} else {
			var toMin = 60000 - (t.getSeconds() * 1000 + t.getMilliseconds());
			var toRamp = Modes.nextRampMs(t);
			clockTimer.interval = Math.max(250, Math.min(toMin, toRamp) + 25);
		}
		clockTimer.restart();
	}

	onFastClockChanged: scheduleClock()
	Component.onCompleted: scheduleClock()

	Connections {
		target: Modes
		function onNightStartChanged() { root.scheduleClock(); }
		function onDayStartChanged() { root.scheduleClock(); }
	}

	Timer {
		id: clockTimer
		onTriggered: root.scheduleClock()
	}

	// Where the panels, the OSD and the toasts show: the focused monitor.
	readonly property var screen: Quickshell.screens.find(s => s.name === Hyprland.focusedMonitor?.name) ?? Quickshell.screens[0] ?? null

	function hasScreen(s): bool {
		return !!s && Quickshell.screens.some(x => x === s);
	}

	Connections {
		target: Quickshell
		function onScreensChanged() {
			if (root.peekScreen !== "" && !Quickshell.screens.some(s => s.name === root.peekScreen))
				root.peekScreen = "";
		}
	}

	// Also emitted for the panel already open, when it is opened on a new mode.
	signal opened(string name, string mode, var params)

	function open(name: string, newMode, opts): void {
		root.screensaver = false;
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
		model: ["launcher-apps", "launcher-emoji", "launcher-clipboard", "launcher-keys", "power", "lock", "actions", "actions-sound", "weather", "notifications", "bar-peek"]

		GlobalShortcut {
			required property string modelData
			appid: "shell"
			name: modelData
			onPressed: {
				if (modelData === "bar-peek")
					root.peekScreen = Hyprland.focusedMonitor?.name ?? "";
				else if (modelData === "lock")
					root.lockScreen();
				else
					root.toggle(...modelData.split("-"));
			}
		}
	}

	IpcHandler {
		target: "lock"

		function lock(): void {
			root.lockScreen(false);
		}

		function lockInstant(): void {
			root.lockScreen(true);
		}

		function refocus(): void {
			if (root.locked)
				root.lockRefocus();
		}

		function status(): string {
			return root.locked ? "locked" : "unlocked";
		}
	}

	IpcHandler {
		target: "screensaver"

		function canIdle(): string {
			if (root.locked || !Prefs.values.screensaverEnabled)
				return "no";
			if (Battery.present && Battery.onBattery && !Prefs.values.screensaverOnBattery)
				return "no";
			return "yes";
		}

		function start(): void {
			root.startScreensaver();
		}

		function idleStart(): void {
			if (canIdle() !== "yes")
				return;
			root.startScreensaver();
		}

		function stop(): void {
			root.screensaver = false;
		}

		function toggle(): void {
			if (root.locked)
				return;
			if (root.screensaver)
				root.screensaver = false;
			else
				root.startScreensaver();
		}

		function status(): string {
			return root.screensaver ? "active" : "inactive";
		}
	}
}
