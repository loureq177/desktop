pragma Singleton
import Quickshell
import QtQuick
import "widgets"

// What the desktop does: { id, name, icon, run } and maybe desc (only what the name does not
// say), active, confirm, alert, tint, group, keywords (synonyms), bind (its key, by description),
// query (the launcher types it instead of running), argument and hint (what to type after it);
// run returning false keeps the launcher.
Singleton {
	id: root

	readonly property string libexec: Quickshell.env("HOME") + "/.local/libexec/hal/"
	readonly property string localBin: Quickshell.env("HOME") + "/.local/bin/"

	// A script of ~/.local/libexec/hal, with its arguments.
	function script(commandLine: string): void {
		var parts = commandLine.split(/\s+/);
		Hypr.exec([root.libexec + parts[0]].concat(parts.slice(1)));
	}

	// A script in a terminal that stays open on the shell after it, as if typed there.
	function terminal(name: string): void {
		Hypr.exec(["ghostty", "+new-window", "-e", "sh", "-c", root.libexec + name + '; exec "$SHELL"']);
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

	// Wait for LockScreen's lock-in animation (0.78 * animNormal) to settle before entering sleep.
	Timer {
		id: suspendDelay
		interval: Math.round(Theme.animNormal * 0.78) + 40
		onTriggered: {
			if (Panels.locked)
				Quickshell.execDetached(["systemctl", "suspend", "--no-ask-password"]);
		}
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (!Panels.locked)
				suspendDelay.stop();
		}
	}

	// Checks logind sleep block inhibitors before locking: when free, plays the lock animation
	// and runs plain `systemctl suspend` (passwordless via polkit); when blocked, tries `-i`
	// (if a polkit rule allows it) and otherwise stays unlocked and notifies which app blocks sleep.
	CommandRunner {
		id: suspendCheck
		mode: "replace"
		command: ["busctl", "call", "org.freedesktop.login1", "/org/freedesktop/login1", "org.freedesktop.login1.Manager", "ListInhibitors", "--json=short"]
		onFinished: (code, out) => {
			var blockers = [];
			if (code === 0) {
				try {
					var rows = JSON.parse(out).data?.[0] ?? [];
					for (var r of rows) {
						if (r[3] === "block" && String(r[0]).split(":").includes("sleep"))
							blockers.push(r[2] ? (r[1] + ": " + r[2]) : r[1]);
					}
				} catch (e) {}
			}
			if (blockers.length === 0) {
				if (Panels.locked) {
					Quickshell.execDetached(["systemctl", "suspend", "--no-ask-password"]);
				} else {
					Panels.lockScreen(false);
					suspendDelay.restart();
				}
				return;
			}
			suspendForce.blockers = blockers;
			suspendForce.run();
		}
	}

	CommandRunner {
		id: suspendForce
		mode: "replace"
		property var blockers: []
		command: ["systemctl", "suspend", "-i", "--no-ask-password"]
		onFinished: code => {
			if (code === 0) {
				Panels.lockScreen(true);
				return;
			}
			Quickshell.execDetached(["notify-send", "-a", "System", "-u", "normal", "Suspend blocked", blockers.join("\n")]);
		}
	}

	function suspend(): void {
		suspendCheck.run();
	}

	// hyprshutdown closes every app, ends Hyprland, then runs `then`; mesa-egl (the
	// machine's own) keeps it off the sleeping NVIDIA GPU.
	function shutdown(then: string, label: string): void {
		const args = ["hyprshutdown", "--top-label", label].concat(then ? ["--post-cmd", then] : []);
		Hypr.exec(["sh", "-c", 'if [ -x "$0" ]; then exec "$0" "$@"; fi; exec "$@"', root.localBin + "mesa-egl", ...args]);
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
		{ id: "record", group: "capture", name: "Stop recording", icon: "circle-stop", alert: true, run: () => Modes.stopRecording() },
		{ id: "record-controls", group: "capture", name: "Recording controls", desc: "Computer audio, microphone, webcam", icon: "video", keywords: "webcam camera mic audio", run: () => open("actions", "record") }
	] : [
		{ id: "record", group: "capture", name: "Record screen", desc: "Computer audio, microphone, webcam", icon: "video", keywords: "video audio mic microphone webcam camera", run: () => open("actions", "record") }
	]).concat([
		{ id: "screenshot", group: "capture", bind: "Capture: Screenshot", name: "Screenshot", desc: "An area, a window or a click for the screen", icon: "camera", run: () => afterClose([libexec + "screenshot", "region"]) },
		{ id: "dictation", group: "capture", bind: "Capture: Dictation", name: "Dictation", desc: "Types what you say", icon: "audio-lines", active: Modes.dictation !== "", keywords: "speech voice", run: () => script("dictation") },
		{ id: "picker", group: "capture", name: "Color picker", desc: "Copies the hex value", icon: "pipette", run: () => afterClose(["hyprpicker", "-a", "--notify"]) },
		{ id: "ocr", group: "capture", name: "OCR", desc: "Copies text from the screen", icon: "scan-text", run: () => afterClose([libexec + "ocr"]) },

		{ id: "dnd", group: "modes", name: "Focus", desc: Modes.focusUntil > 0 ? () => Modes.timerText(Modes.focusLeft) + " left" : "Silences notifications", icon: "bell-off", active: Modes.focus, tint: Theme.warning, keywords: "dnd do not disturb silence", argument: Modes.focus ? "" : "duration", hint: "25, 1h 30, 90s", run: () => { Modes.focus = !Modes.focus; } },
		{ id: "nightlight", group: "modes", name: "Warm light", desc: "Turns on at " + Modes.nightStart, icon: "moon", active: Modes.nightLight, tint: Theme.warning, keywords: "night light blue light warmth redshift", run: () => Modes.toggleNightLight() },
		Modes.timerActive
			? { id: "timer", group: "modes", name: "Stop timer", desc: () => Modes.timerText(Modes.timerLeft) + " left", icon: "timer", keywords: "countdown alarm", run: () => script("timer stop") }
			: { id: "timer", group: "modes", name: "Timer", icon: "timer", keywords: "countdown alarm", query: "/timer ", argument: "duration", hint: "25, 1h 30, 90s", run: () => script("timer") },
		{ id: "awake", group: "modes", name: "Keep awake", icon: "coffee", active: Modes.awake, keywords: "caffeine", run: () => script("awake-toggle") }
	].concat(Modes.batteryCareSupported ? [
		{ id: "batterycare", group: "modes", name: "Battery care", desc: "Stops charging short of full to preserve battery health", icon: "battery-medium", active: Modes.batteryCare, tint: Theme.accentGreen, keywords: "battery charge limit threshold conservation care", run: () => script("battery-care") }
	] : [], Settings.powerProfiles.length > 1 ? [
		{ id: "power-profile", group: "modes", name: "Cycle power profile", desc: () => Settings.powerProfileLabel, icon: "gauge", keywords: "power profile performance balanced saver battery cpu tdp", run: () => Settings.cyclePowerProfile() }
	] : [], [

		{ id: "sound", group: "connections", bind: "System & Tools: Sound", name: "Sound", desc: "Output, microphone", icon: "volume-2", keywords: "audio speakers headphones input", run: () => open("actions", "sound") },
		{ id: "mic", group: "connections", name: Audio.inputMuted ? "Unmute microphone" : "Mute microphone", icon: Audio.inputMuted ? "mic" : "mic-off", keywords: "mic", run: () => Audio.toggleInputMute() },
		{ id: "network", group: "connections", name: "Network", icon: "wifi", keywords: "wifi wireless internet network dns vpn tailscale", run: () => open("actions", "network") },
		{ id: "bluetooth", group: "connections", name: "Bluetooth", icon: "bluetooth", keywords: "headphones", run: () => open("actions", "bluetooth") },
		{ id: "cloud", group: "connections", name: "Cloud drive", desc: "Mount cloud storage as a folder in ~", icon: "cloud", keywords: "rclone google drive onedrive dropbox nextcloud proton sync", run: () => terminal("cloud-drive add") },

		{ id: "theme", group: "appearance", name: "Theme", desc: "Switch color scheme and matching wallpaper", icon: "palette", keywords: "colors palette dark look appearance", run: () => open("look", "theme") },
		{ id: "wallpaper", group: "appearance", name: "Wallpaper", desc: "Pick a desktop background", icon: "image", keywords: "background picture image look", run: () => open("look", "wallpaper") },
		{ id: "accent", group: "appearance", name: "Accent", desc: "Change the highlight color", icon: "droplet", keywords: "accent color highlight tint look", run: () => open("look", "accent") },

		{ id: "settings", group: "system", name: "Settings", icon: "settings", keywords: "config preferences", run: () => open("launcher", "settings") },
		{ id: "clipboard", group: "system", bind: "Launcher: Clipboard", name: "Clipboard", icon: "clipboard", keywords: "history paste", run: () => open("launcher", "clipboard") },
		{ id: "emoji", group: "system", bind: "Launcher: Emoji", name: "Emoji", icon: "smile", keywords: "smiley", run: () => open("launcher", "emoji") },
		{ id: "keys", group: "system", bind: "Launcher: Shortcuts", name: "Shortcuts", icon: "keyboard", keywords: "shortcuts hotkeys binds", run: () => open("launcher", "keys") },
		{ id: "actions", group: "system", bind: "System & Tools: Actions", name: "Actions", desc: "Volume, brightness and the switches", icon: "sliders-horizontal", keywords: "quick settings", run: () => open("actions", "") },
		{ id: "weather", group: "system", bind: "System & Tools: Weather", name: "Weather", icon: "cloud-sun", run: () => open("weather", "") },
		{ id: "notifications", group: "system", bind: "Notifications: Toggle notification center", name: "Notifications", icon: "bell", run: () => open("notifications", "") },
		{ id: "sysupdate", group: "system", name: "System update", icon: "package", keywords: "sysupdate", run: () => terminal("sysupdate") },
		{ id: "sysclean", group: "system", name: "System cleanup", desc: "Caches, orphaned packages, the trash", icon: "trash", keywords: "sysclean", run: () => terminal("sysclean") },
		{ id: "debug", group: "system", name: "Debug mode", desc: "Track shell and system errors", icon: "bug", active: Modes.debug, tint: Modes.debugErrors > 0 ? Theme.critical : Theme.warning, keywords: "debug errors warnings log diagnostics", run: () => script("shell-debug toggle") },
		{ id: "debug-log", group: "system", name: "Debug log", desc: "View recorded shell and system errors", icon: "terminal", keywords: "debug errors warnings log journal", run: () => terminal("shell-debug log") },
		{ id: "debug-clear", group: "system", name: "Clear debug log", desc: "Reset recorded runtime errors", icon: "trash", keywords: "debug clear reset log", run: () => script("shell-debug clear") },

		{ id: "power", group: "session", bind: "Session: Power menu", name: "Power menu", icon: "power", keywords: "shutdown session", run: () => open("power", "") },
		{ id: "screensaver", group: "session", name: "Screensaver", desc: "Terminal-style animated screensaver", icon: "terminal", keywords: "idle screen saver topo ascii", run: () => Panels.startScreensaver() },
		{ id: "lock", group: "session", name: "Lock", icon: "lock", run: () => Panels.lockScreen() },
		{ id: "suspend", group: "session", name: "Suspend", icon: "bed", run: () => root.suspend() },
		{ id: "logout", group: "session", name: "Log out", icon: "log-out", confirm: "log out", keywords: "logout exit", run: () => shutdown("", "Logging out…") },
		{ id: "reboot", group: "session", name: "Reboot", icon: "rotate-cw", confirm: "reboot", run: () => shutdown("systemctl reboot --no-wall", "Rebooting…") },
		{ id: "poweroff", group: "session", name: "Power off", icon: "power", confirm: "power off", keywords: "shutdown", run: () => shutdown("systemctl poweroff --no-wall", "Powering off…") }
	]))
}
