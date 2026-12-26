pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import "widgets"

// The backlight in percent, -1 when there is none; sysfs reports no changes, so
// whatever changes it calls read().
Singleton {
	id: root

	property int percent: -1

	// The keys changed it: the OSD shows the new level.
	signal adjusted()
	// A key pressed past 0 or 100: the OSD bounces that way.
	signal atLimit(int direction)

	// Panels focused on a brightness control (track()): once the level changes, they hold the dim off.
	property var watchers: ({})
	property var holders: ({})
	readonly property bool adjusting: Object.keys(holders).length > 0

	function track(name: string, active: bool): void {
		if (!!watchers[name] !== active) {
			var nextW = Object.assign({}, watchers);
			if (active)
				nextW[name] = true;
			else
				delete nextW[name];
			watchers = nextW;
		}
		if (!active && holders[name]) {
			var nextH = Object.assign({}, holders);
			delete nextH[name];
			holders = nextH;
		}
	}

	function read(): void {
		if (writer.busy) {
			readAfterWrite = true;
			return;
		}
		if (!query.running) {
			queryGen = writeGen;
			query.running = true;
		}
	}

	function setPercent(value: real): void {
		if (percent < 0)
			return;
		writeGen++;
		percent = Math.max(0, Math.min(100, Math.round(value)));
		var watched = Object.keys(watchers);
		if (watched.length > 0) {
			var next = Object.assign({}, holders);
			for (const name of watched)
				next[name] = true;
			holders = next;
		}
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
	property int writeGen: 0
	property int queryGen: 0
	property bool readAfterWrite: false

	// One brightnessctl at a time: a level set meanwhile (a slider drag, a held key) goes
	// out as it ends, so the last one sticks.
	function write(): void {
		if (percent === written)
			return;
		written = percent;
		writer.run(["brightnessctl", "-q", "-c", "backlight", "set", percent + "%"]);
	}

	Component.onCompleted: read()

	Process {
		id: query

		command: ["brightnessctl", "-c", "backlight", "-m"]
		stdout: StdioCollector {
			// "amdgpu_bl1,backlight,128,50%,255"
			onStreamFinished: {
				if (writer.busy || root.queryGen !== root.writeGen)
					return;
				var value = parseInt(this.text.split("\n")[0].split(",")[3]);
				if (!isNaN(value))
					root.percent = root.written = Math.max(0, Math.min(100, value));
			}
		}
	}

	CommandRunner {
		id: writer
		onSettled: {
			if (root.readAfterWrite) {
				root.readAfterWrite = false;
				root.read();
			}
		}
	}

	// What the keys press (binds.lua): no process for a step. SHIFT: half the step.
	Variants {
		model: [
			{ name: "brightness-up", delta: 10 },
			{ name: "brightness-down", delta: -10 },
			{ name: "brightness-up-fine", delta: 5 },
			{ name: "brightness-down-fine", delta: -5 }
		]

		GlobalShortcut {
			required property var modelData
			appid: "shell"
			name: modelData.name
			onPressed: root.step(modelData.delta)
		}
	}
}
