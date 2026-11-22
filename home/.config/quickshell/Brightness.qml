pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick

// The backlight in percent, -1 when there is none; sysfs reports no changes, so
// whatever changes it calls refresh().
Singleton {
	id: root

	property int percent: -1

	// The keys changed it: the OSD shows the new level.
	signal adjusted()
	// A key pressed past 0 or 100: the OSD bounces that way.
	signal atLimit(int direction)
	// Any level set, not one read back: a panel on its brightness control lifts the dim.
	signal levelSet()

	// A brightness control in use, by name (hold()): the panels lift their dim so the level
	// shows as it is.
	property var holders: ({})
	readonly property bool adjusting: Object.keys(holders).length > 0

	function hold(name: string, on: bool): void {
		if (!!holders[name] === on)
			return;
		var next = Object.assign({}, holders);
		if (on)
			next[name] = true;
		else
			delete next[name];
		holders = next;
	}

	function read(): void {
		if (!query.running)
			query.running = true;
	}

	function setPercent(value: real): void {
		if (percent < 0)
			return;
		percent = Math.max(0, Math.min(100, Math.round(value)));
		levelSet();
		write();
	}

	function step(delta: int): void {
		if (percent < 0)
			return;
		var edge = (delta > 0 && percent >= 100) || (delta < 0 && percent <= 0);
		setPercent(percent + delta);
		adjusted();
		if (edge)
			atLimit(Math.sign(delta));
	}

	// What the backlight was last told.
	property int written: -1

	// One brightnessctl at a time: a level set meanwhile (a slider drag, a held key) goes
	// out as it ends, so the last one sticks.
	function write(): void {
		if (writer.running || percent === written)
			return;
		written = percent;
		writer.command = ["brightnessctl", "-q", "-c", "backlight", "set", percent + "%"];
		writer.running = true;
	}

	Component.onCompleted: read()

	Process {
		id: query

		command: ["brightnessctl", "-c", "backlight", "-m"]
		stdout: StdioCollector {
			// "amdgpu_bl1,backlight,128,50%,255"
			onStreamFinished: {
				var value = parseInt(this.text.split("\n")[0].split(",")[3]);
				if (!isNaN(value))
					root.percent = root.written = Math.max(0, Math.min(100, value));
			}
		}
	}

	Process {
		id: writer
		onExited: root.write()
	}

	// What the keys press (binds.lua): no process for a step.
	GlobalShortcut {
		appid: "shell"
		name: "brightness-up"
		onPressed: root.step(10)
	}

	GlobalShortcut {
		appid: "shell"
		name: "brightness-down"
		onPressed: root.step(-10)
	}

	// With SHIFT: half the step.
	GlobalShortcut {
		appid: "shell"
		name: "brightness-up-fine"
		onPressed: root.step(5)
	}

	GlobalShortcut {
		appid: "shell"
		name: "brightness-down-fine"
		onPressed: root.step(-5)
	}
}
