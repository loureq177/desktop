pragma Singleton
import Quickshell
import QtQuick

// What the desktop does: { id, name, desc, icon, run } and maybe active, confirm, alert,
// tint, group, keywords (synonyms), bind (its key, by description), query (the launcher types it
// instead of running); run returning false keeps the launcher.
Singleton {
	id: root

	readonly property string bin: Quickshell.env("HOME") + "/.local/bin/"

	// A script of ~/.local/bin, with its arguments.
	function script(commandLine: string): void {
		Hypr.exec(["sh", "-c", root.bin + commandLine]);
	}

	// A script in a terminal that stays open on the shell after it, as if typed there.
	function terminal(name: string): void {
		Hypr.exec(["ghostty", "+new-window", "-e", "sh", "-c", root.bin + name + '; exec "$SHELL"']);
	}

	// What a desktop entry runs, as argv.
	function entryCommand(entry: var): var {
		return entry.runInTerminal ? ["ghostty", "+new-window", "-e"].concat(entry.command) : entry.command;
	}

	// What picks from the screen starts once the panel that asked has slid
	// away, so that it is not in the picture.
	function capture(commandLine: string): void {
		Panels.close();
		Hypr.exec(["sh", "-c", "sleep " + (Theme.animNormal + 50) / 1000 + " && " + commandLine]);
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
		{ id: "record", group: "capture", name: "Stop recording", desc: "Saves the screen recording", icon: "circle-stop", alert: true, run: () => script("record-screen") }
	] : [
		{ id: "record", group: "capture", name: "Record screen", desc: "An area, a window or a monitor", icon: "video", keywords: "video", run: () => capture(bin + "record-screen") },
		{ id: "record-mic", group: "capture", name: "Record screen with microphone", desc: "Your voice mixed in", icon: "mic", run: () => capture(bin + "record-screen --mic") },
		{ id: "record-cam", group: "capture", name: "Record screen with microphone and camera", desc: "Your voice and a camera overlay", icon: "webcam", keywords: "webcam", run: () => capture(bin + "record-screen --mic --cam") }
	]).concat([
		{ id: "screenshot", group: "capture", bind: "Capture: Screenshot", name: "Screenshot", desc: "An area, a window or a click for the screen", icon: "camera", run: () => capture(bin + "screenshot region") },
		{ id: "dictation", group: "capture", bind: "Capture: Dictation", name: "Dictation", desc: "Types what you say", icon: "audio-lines", active: Modes.dictation !== "", keywords: "speech voice", run: () => script("dictation") },
		{ id: "picker", group: "capture", name: "Color picker", desc: "Copies the hex value", icon: "pipette", run: () => capture("hyprpicker -a --notify") },
		{ id: "ocr", group: "capture", name: "OCR", desc: "Copies text from the screen", icon: "scan-text", run: () => capture(bin + "ocr") },

		{ id: "dnd", group: "modes", name: "Focus", desc: "Silences notifications", icon: "bell-off", active: Notifications.dnd, tint: Theme.warning, keywords: "dnd do not disturb silence", run: () => { Notifications.dnd = !Notifications.dnd; } },
		{ id: "nightlight", group: "modes", name: "Night light", desc: "Turns on at " + Settings.clockLabel(Modes.nightStart), icon: "moon", active: Modes.nightLight, tint: Theme.warning, keywords: "blue light", run: () => Modes.toggleNightLight() },
		Modes.timerLeft > 0
			? { id: "timer", group: "modes", name: "Stop timer", desc: Modes.timerText(Modes.timerLeft) + " left", icon: "timer", keywords: "countdown alarm", run: () => script("timer stop") }
			: { id: "timer", group: "modes", name: "Timer", desc: "Counts down: /timer 25", icon: "timer", keywords: "countdown alarm", query: "/timer ", run: () => script("timer") },
		{ id: "darkmode", group: "modes", name: "Dark mode", desc: "The whole desktop dark or light", icon: "contrast", active: !Theme.light, keywords: "light theme appearance night", run: () => script("apply-ui --set=theme.mode=" + (Theme.light ? "dark" : "light")) },
		{ id: "awake", group: "modes", name: "Keep awake", desc: "Keeps the screen on", icon: "coffee", active: Modes.awake, keywords: "caffeine", run: () => script("awake-toggle") },
		...(Modes.batteryCareSupported ? [
			{ id: "batterycare", group: "modes", name: "Battery care", desc: "Stops charging short of full", icon: "battery-medium", active: Modes.batteryCare, tint: Theme.accentGreen, keywords: "charge limit", run: () => script("battery-care") }
		] : []),

		{ id: "wifi", group: "connections", name: "Wi-Fi", desc: "Networks", icon: "wifi", keywords: "wifi internet", run: () => open("actions", "wifi") },
		{ id: "bluetooth", group: "connections", name: "Bluetooth", desc: "Devices", icon: "bluetooth", keywords: "headphones", run: () => open("actions", "bluetooth") },

		{ id: "windows", group: "system", bind: "Launcher: Open windows", name: "Open windows", desc: "Every window, on any workspace", icon: "app-window", keywords: "overview apps switcher running", run: () => open("launcher", "windows") },
		{ id: "settings", group: "system", bind: "Launcher: Settings", name: "Settings", desc: "Displays, sound, appearance, keyboard, mouse, sleep", icon: "settings", keywords: "config preferences", run: () => open("launcher", "settings") },
		{ id: "clipboard", group: "system", bind: "Launcher: Clipboard", name: "Clipboard", desc: "What was copied", icon: "clipboard", keywords: "history paste", run: () => open("launcher", "clipboard") },
		{ id: "emoji", group: "system", bind: "Launcher: Emoji", name: "Emoji", desc: "Pick one: pasted and copied", icon: "smile", keywords: "smiley", run: () => open("launcher", "emoji") },
		{ id: "keys", group: "system", bind: "Launcher: Shortcuts", name: "Shortcuts", desc: "See, change, remove or add shortcuts", icon: "keyboard", keywords: "shortcuts hotkeys binds", run: () => open("launcher", "keys") },
		{ id: "actions", group: "system", bind: "System & Tools: Actions", name: "Actions", desc: "Volume, brightness and the switches", icon: "sliders-horizontal", keywords: "quick settings", run: () => open("actions", "") },
		{ id: "weather", group: "system", bind: "System & Tools: Weather", name: "Weather", desc: "The forecast", icon: "cloud-sun", run: () => open("weather", "") },
		{ id: "notifications", group: "system", bind: "Notifications: Toggle notification center", name: "Notifications", desc: "The notification center", icon: "bell", run: () => open("notifications", "") },
		{ id: "cloud-drive", group: "system", name: "Add cloud drive", desc: "Google Drive, OneDrive or Dropbox as a folder", icon: "cloud", keywords: "mount rclone", run: () => terminal("cloud-drive add") },
		{ id: "sysupdate", group: "system", name: "System update", desc: "Upgrades the packages", icon: "package", keywords: "sysupdate", run: () => terminal("sysupdate") },
		{ id: "sysclean", group: "system", name: "System cleanup", desc: "Caches, orphaned packages, the trash", icon: "trash", keywords: "sysclean", run: () => terminal("sysclean") },

		{ id: "power", group: "session", bind: "Session: Power menu", name: "Power menu", desc: "Lock, suspend, log out, reboot, power off", icon: "power", keywords: "shutdown session", run: () => open("launcher", "power") },
		{ id: "lock", group: "session", name: "Lock", desc: "Locks the screen", icon: "lock", run: () => Hypr.exec(["loginctl", "lock-session"]) },
		{ id: "suspend", group: "session", name: "Suspend", desc: "Locks and sleeps", icon: "bed", run: () => Hypr.exec(["sh", "-c", "loginctl lock-session && systemctl suspend"]) },
		{ id: "logout", group: "session", name: "Log out", desc: "Closes the apps, ends the session", icon: "log-out", confirm: "log out", keywords: "logout exit", run: () => shutdown("", "Logging out…") },
		{ id: "reboot", group: "session", name: "Reboot", desc: "Closes the apps, reboots", icon: "rotate-cw", confirm: "reboot", run: () => shutdown("systemctl reboot --no-wall", "Rebooting…") },
		...(Modes.dgpuSupported ? [Modes.dgpuOff
			? { id: "dgpu", group: "session", name: "Reboot with dGPU", desc: "For external screens and games", icon: "rotate-cw", confirm: "reboot", keywords: "nvidia gpu", run: () => shutdown(root.bin + "dgpu on; systemctl reboot --no-wall", "Rebooting…") }
			: { id: "dgpu", group: "session", name: "Reboot without dGPU", desc: "Faster boot, no screens on its ports", icon: "rotate-cw", confirm: "reboot", keywords: "nvidia gpu integrated", run: () => shutdown(root.bin + "dgpu off; systemctl reboot --no-wall", "Rebooting…") }
		] : []),
		{ id: "poweroff", group: "session", name: "Power off", desc: "Closes the apps, powers off", icon: "power", confirm: "power off", keywords: "shutdown", run: () => shutdown("systemctl poweroff --no-wall", "Powering off…") }
	])
}
