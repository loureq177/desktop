pragma Singleton
import Quickshell
import Quickshell.Hyprland
import QtQuick
import "widgets"

// Read-only list of Hyprland's binds and the shell's own keys, for the launcher's
// shortcuts sheet (SUPER + /) and keycap hints across the shell.
Singleton {
	id: root

	// { id, category, action, chord }, one line per description+modifiers (e.g. SUPER + 1..9).
	property var entries: []
	property bool loaded: false

	readonly property var keyNames: ({
		"comma": ",", "period": ".", "slash": "/", "space": "SPACE", "return": "ENTER",
		"escape": "ESC", "print": "PRINT", "left": "←", "down": "↓", "up": "↑", "right": "→",
		"minus": "-", "equal": "=", "semicolon": ";", "apostrophe": "'",
		"bracketleft": "[", "bracketright": "]", "backslash": "\\", "grave": "`",
		"mouse:272": "LEFT DRAG", "mouse:273": "RIGHT DRAG",
		"mouse_down": "SCROLL ↓", "mouse_up": "SCROLL ↑",
		"xf86audioraisevolume": "VOL ↑", "xf86audiolowervolume": "VOL ↓",
		"xf86audiomute": "MUTE", "xf86audiomicmute": "MIC MUTE",
		"xf86monbrightnessup": "BRIGHT ↑", "xf86monbrightnessdown": "BRIGHT ↓",
		"xf86audionext": "NEXT", "xf86audiopause": "PLAY/PAUSE",
		"xf86audioplay": "PLAY/PAUSE", "xf86audioprev": "PREV", "xf86audiostop": "STOP"
	})

	readonly property var shellEntries: [
		{ category: "In the launcher", chord: "/", action: "Filter commands", icon: "terminal" },
		{ category: "In the launcher", chord: "=", action: "Calculate an expression", icon: "calculator" },
		{ category: "In the launcher", chord: "CTRL + R", action: "Reset the selected setting", icon: "rotate-ccw" },
		{ category: "In the launcher", chord: "DELETE × 2", action: "Hide the app picked (Settings › Desktop shows it again)", icon: "eye-off" },
		{ category: "Mouse", chord: "RIGHT-CLICK BAR ICON", action: "Close a special workspace", special: true },
		{ category: "Gestures", chord: "3 FINGERS ↔", action: "Switch workspace" },
		{ category: "Gestures", chord: "3 FINGERS ↑", action: "Open the last special workspace", special: true },
		{ category: "Gestures", chord: "3 FINGERS ↓", action: "Hide the special workspace", special: true }
	]

	readonly property var modifiers: [
		{ bit: 64, label: "SUPER" },
		{ bit: 4, label: "CTRL" },
		{ bit: 8, label: "ALT" },
		{ bit: 128, label: "ALTGR" },
		{ bit: 1, label: "SHIFT" }
	]

	function chordOf(mask: int, label: string): string {
		return modifiers.filter(m => mask & m.bit).map(m => m.label).concat([label]).join(" + ");
	}

	function keyLabel(key: string): string {
		return keyNames[key.toLowerCase()] ?? key.toUpperCase();
	}

	function keysLabel(keys: var): string {
		if (keys.length > 2 && keys.every((k, i) => /^\d$/.test(k) && (i === 0 || Number(k) === Number(keys[i - 1]) + 1)))
			return keys[0] + ".." + keys[keys.length - 1];
		var arrows = keys.filter(k => "←↓↑→".includes(k));
		var rest = keys.filter(k => !arrows.includes(k));
		return rest.length > 0 && arrows.length > 0 ? rest.join(" ") + " / " + arrows.join(" ") : keys.join(" ");
	}

	function parse(binds: var): var {
		var lines = [];
		var byName = {};
		for (const b of binds) {
			var desc = (b.description || "").trim();
			var key = (b.key || "").trim();
			var cut = desc.indexOf(": ");
			if (cut < 0 || !key || b.submap || desc === "Capture: Cancel dictation")
				continue;
			var name = (b.modmask || 0) + desc;
			if (!byName[name]) {
				byName[name] = { id: desc, category: desc.slice(0, cut), action: desc.slice(cut + 2), mask: b.modmask || 0, keys: [] };
				lines.push(byName[name]);
			}
			byName[name].keys.push(key);
		}
		return lines.map(l => ({
			id: l.id,
			category: l.category,
			action: l.action,
			chord: chordOf(l.mask, keysLabel(l.keys.map(keyLabel)))
		}));
	}

	function reload(): void {
		bindsProc.run();
	}

	function chordFor(id: string): string {
		return root.entries.find(e => e.id === id)?.chord ?? "";
	}

	function prose(chord: string): string {
		return chord.split(" + ").map(k => /^[A-Z]{2,}$/.test(k) ? k.charAt(0) + k.slice(1).toLowerCase() : k).join("+");
	}

	Component.onCompleted: reload()

	Connections {
		target: Hyprland
		function onRawEvent(ev) {
			if (ev.name === "configreloaded")
				root.reload();
		}
	}

	CommandRunner {
		id: bindsProc
		command: ["hyprctl", "-j", "binds"]
		onFinished: (code, out) => {
			var binds = [];
			try {
				binds = JSON.parse(out);
			} catch (e) {}
			root.entries = root.parse(binds).concat(root.shellEntries.filter(e => !e.special || Prefs.specials.length > 0));
			root.loaded = true;
		}
	}
}
