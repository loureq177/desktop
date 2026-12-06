pragma Singleton
import Quickshell
import QtQuick

// What the desktop does: { id, name, icon, run } and maybe desc (only what the name does not
// say), active, confirm, alert, tint, group, keywords (synonyms), bind (its key, by description),
// query (the launcher types it instead of running) with argument and hint (what to type after it);
// run returning false keeps the launcher.
Singleton {
	id: root

	readonly property string bin: Quickshell.env("HOME") + "/.local/bin/"

	// A script of ~/.local/bin, with its arguments.
	function script(commandLine: string): void {
		var parts = commandLine.split(/\s+/);
		Hypr.exec([root.bin + parts[0]].concat(parts.slice(1)));
	}

	// A script in a terminal that stays open on the shell after it, as if typed there.
	function terminal(name: string): void {
		Hypr.exec(["ghostty", "+new-window", "-e", "sh", "-c", root.bin + name + '; exec "$SHELL"']);
	}

	// Resolves a data: URI, bundled shell icon ("icons/..."), or freedesktop theme icon name.
	function iconSource(name: string): string {
		if (!name)
			return "";
		if (name.startsWith("data:"))
			return name;
		return name.startsWith("icons/") ? "file://" + Quickshell.shellDir + "/" + name : Quickshell.iconPath(name, true);
	}

	// What a desktop entry runs, as argv.
	function entryCommand(entry: var): var {
		return entry.runInTerminal ? ["ghostty", "+new-window", "-e"].concat(entry.command) : entry.command;
	}

	// What picks from the screen (or locks / suspends) starts once the panel that asked
	// has closed completely, so it is neither in the picture nor frozen mid-fade.
	property var pendingAfterClose: null
	Timer {
		id: closeDelay
		interval: Theme.animNormal + 50
		onTriggered: root.runPendingAfterClose()
	}
	Timer {
		id: closeSettle
		interval: 40
		onTriggered: root.runPendingAfterClose()
	}
	function runPendingAfterClose(): void {
		closeDelay.stop();
		closeSettle.stop();
		var argv = root.pendingAfterClose;
		root.pendingAfterClose = null;
		if (argv)
			Hypr.exec(argv);
	}
	Connections {
		target: Panels
		function onWindowsShownChanged() {
			if (root.pendingAfterClose && Panels.windowsShown === 0) {
				closeDelay.stop();
				closeSettle.restart();
			}
		}
	}
	function afterClose(argv: var): void {
		Panels.close();
		if (Panels.windowsShown === 0) {
			Hypr.exec(argv);
			return;
		}
		pendingAfterClose = argv;
		closeSettle.stop();
		closeDelay.restart();
	}

	// hyprshutdown closes every app, ends Hyprland, then runs `then`; mesa-egl (the
	// machine's own) keeps it off the sleeping NVIDIA GPU.
	function shutdown(then: string, label: string): void {
		const args = ["hyprshutdown", "--top-label", label].concat(then ? ["--post-cmd", then] : []);
		Hypr.exec(["sh", "-c", 'if [ -x "$0" ]; then exec "$0" "$@"; fi; exec "$@"', root.bin + "mesa-egl", ...args]);
	}

	function open(panel: string, mode): bool {
		Panels.open(panel, mode);
		return false;
	}

	function get(id: string): var {
		return all.find(c => c.id === id) ?? null;
	}

	function run(id: string): void {
		get(id)?.run();
	}

	// The name the launcher lists a command under.
	function label(c: var): string {
		return c.active ? "Turn off " + c.name : c.name;
	}

	// The most used first: the "/" list shows them in this order, and a name
	// that matches two of them picks the first.
	readonly property var all: (Modes.recording ? [
		{ id: "record", group: "capture", name: "Stop recording", icon: "circle-stop", alert: true, run: () => script("record-screen") }
	] : [
		{ id: "record", group: "capture", name: "Record screen", desc: "An area, a window or a monitor", icon: "video", keywords: "video", run: () => afterClose([bin + "record-screen"]) },
		{ id: "record-mic", group: "capture", name: "Record screen with microphone", icon: "mic", run: () => afterClose([bin + "record-screen", "--mic"]) },
		{ id: "record-cam", group: "capture", name: "Record screen with microphone and camera", icon: "webcam", keywords: "webcam", run: () => afterClose([bin + "record-screen", "--mic", "--cam"]) }
	]).concat([
		{ id: "screenshot", group: "capture", bind: "Capture: Screenshot", name: "Screenshot", desc: "An area, a window or a click for the screen", icon: "camera", run: () => afterClose([bin + "screenshot", "region"]) },
		{ id: "dictation", group: "capture", bind: "Capture: Dictation", name: "Dictation", desc: "Types what you say", icon: "audio-lines", active: Modes.dictation !== "", keywords: "speech voice", run: () => script("dictation") },
		{ id: "picker", group: "capture", name: "Color picker", desc: "Copies the hex value", icon: "pipette", run: () => afterClose(["hyprpicker", "-a", "--notify"]) },
		{ id: "ocr", group: "capture", name: "OCR", desc: "Copies text from the screen", icon: "scan-text", run: () => afterClose([bin + "ocr"]) },

		{ id: "dnd", group: "modes", name: "Focus", desc: "Silences notifications", icon: "bell-off", active: Notifications.dnd, tint: Theme.warning, keywords: "dnd do not disturb silence", run: () => { Notifications.dnd = !Notifications.dnd; } },
		{ id: "nightlight", group: "modes", name: "Night light", desc: "Turns on at " + Modes.nightStart, icon: "moon", active: Modes.nightLight, tint: Theme.warning, keywords: "blue light", run: () => Modes.toggleNightLight() },
		Modes.timerActive
			? { id: "timer", group: "modes", name: "Stop timer", desc: () => Modes.timerText(Modes.timerLeft) + " left", icon: "timer", keywords: "countdown alarm", run: () => script("timer stop") }
			: { id: "timer", group: "modes", name: "Timer", icon: "timer", keywords: "countdown alarm", query: "/timer ", argument: "duration", hint: "25, 1h 30, 90s", run: () => script("timer") },
		{ id: "awake", group: "modes", name: "Keep awake", icon: "coffee", active: Modes.awake, keywords: "caffeine", run: () => script("awake-toggle") },
		...(Modes.batteryCareSupported ? [
			{ id: "batterycare", group: "modes", name: "Battery care", desc: "Stops charging short of full", icon: "battery-medium", active: Modes.batteryCare, tint: Theme.accentGreen, keywords: "charge limit", run: () => script("battery-care") }
		] : []),

		{ id: "sound", group: "connections", name: "Sound", desc: "Output, microphone", icon: "volume-2", keywords: "audio speakers headphones input", run: () => open("actions", "sound") },
		{ id: "mic", group: "connections", name: Audio.inputMuted ? "Unmute microphone" : "Mute microphone", icon: Audio.inputMuted ? "mic" : "mic-off", keywords: "mic", run: () => Audio.toggleInputMute() },
		{ id: "wifi", group: "connections", name: "Wi-Fi", icon: "wifi", keywords: "wifi internet", run: () => open("actions", "wifi") },
		{ id: "bluetooth", group: "connections", name: "Bluetooth", icon: "bluetooth", keywords: "headphones", run: () => open("actions", "bluetooth") },

		{ id: "settings", group: "system", bind: "Launcher: Settings", name: "Settings", icon: "settings", keywords: "config preferences", run: () => open("launcher", "settings") },
		{ id: "clipboard", group: "system", bind: "Launcher: Clipboard", name: "Clipboard", icon: "clipboard", keywords: "history paste", run: () => open("launcher", "clipboard") },
		{ id: "emoji", group: "system", bind: "Launcher: Emoji", name: "Emoji", icon: "smile", keywords: "smiley", run: () => open("launcher", "emoji") },
		{ id: "keys", group: "system", bind: "Launcher: Shortcuts", name: "Shortcuts", icon: "keyboard", keywords: "shortcuts hotkeys binds", run: () => open("launcher", "keys") },
		{ id: "actions", group: "system", bind: "System & Tools: Actions", name: "Actions", desc: "Volume, brightness and the switches", icon: "sliders-horizontal", keywords: "quick settings", run: () => open("actions", "") },
		{ id: "weather", group: "system", bind: "System & Tools: Weather", name: "Weather", icon: "cloud-sun", run: () => open("weather", "") },
		{ id: "notifications", group: "system", bind: "Notifications: Toggle notification center", name: "Notifications", icon: "bell", run: () => open("notifications", "") },
		{ id: "sysupdate", group: "system", name: "System update", icon: "package", keywords: "sysupdate", run: () => terminal("sysupdate") },
		{ id: "sysclean", group: "system", name: "System cleanup", desc: "Caches, orphaned packages, the trash", icon: "trash", keywords: "sysclean", run: () => terminal("sysclean") },

		{ id: "power", group: "session", bind: "Session: Power menu", name: "Power menu", icon: "power", keywords: "shutdown session", run: () => open("launcher", "power") },
		{ id: "lock", group: "session", name: "Lock", icon: "lock", run: () => afterClose(["loginctl", "lock-session"]) },
		{ id: "suspend", group: "session", name: "Suspend", icon: "bed", run: () => afterClose(["sh", "-c", "loginctl lock-session && systemctl suspend"]) },
		{ id: "logout", group: "session", name: "Log out", icon: "log-out", confirm: "log out", keywords: "logout exit", run: () => shutdown("", "Logging out…") },
		{ id: "reboot", group: "session", name: "Reboot", icon: "rotate-cw", confirm: "reboot", run: () => shutdown("systemctl reboot --no-wall", "Rebooting…") },
		...(Modes.dgpuSupported ? [Modes.dgpuOff
			? { id: "dgpu", group: "session", name: "Reboot with dGPU", desc: "For external screens and games", icon: "cpu", confirm: "reboot", keywords: "nvidia gpu", run: () => shutdown(root.bin + "dgpu on; systemctl reboot --no-wall", "Rebooting…") }
			: { id: "dgpu", group: "session", name: "Reboot without dGPU", desc: "Faster boot, no screens on its ports", icon: "cpu", confirm: "reboot", keywords: "nvidia gpu integrated", run: () => shutdown(root.bin + "dgpu off; systemctl reboot --no-wall", "Rebooting…") }
		] : []),
		{ id: "poweroff", group: "session", name: "Power off", icon: "power", confirm: "power off", keywords: "shutdown", run: () => shutdown("systemctl poweroff --no-wall", "Powering off…") }
	])
}
