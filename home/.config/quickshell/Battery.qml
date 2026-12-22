pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick
import "widgets"

Singleton {
	id: root

	readonly property var device: UPower.devices.values.find(d => d.isLaptopBattery && d.isPresent) ?? null
	readonly property bool present: device !== null
	readonly property int percent: device ? Math.round(device.percentage * 100) : 0
	// The kernel's word, read here: plugging in a charger can come with no event at all,
	// and UPower then only notices at its next poll, half a minute on.
	property string kernelStatus: ""
	// The charger's uevent comes at once; the battery's status ~2.3 s later and UPower's
	// ~3 s (2026-11-18). Until the status moves, the guess the charger's event gives.
	property bool plugChanged: false
	property string guessFrom: ""
	property string guess: ""
	readonly property string status: plugChanged ? guess : kernelStatus
	readonly property bool full: status === "Full"
	readonly property bool charging: status === "Charging"
	readonly property bool onBattery: status === "Discharging"
	// On the charger, battery care's "Not charging" too: the charger's event shows at once.
	readonly property bool plugged: charging || full || status === "Not charging"
	readonly property bool critical: !plugged && percent <= 10
	readonly property bool low: !plugged && percent <= 30
	readonly property color color: critical ? Theme.critical
		: low ? Theme.warning
		: Theme.textMain

	function etaText(seconds: real, suffix: string): string {
		if (!isFinite(seconds) || seconds < 60 || seconds > 48 * 3600)
			return "";
		var mins = Math.round(seconds / 60);
		var h = Math.floor(mins / 60);
		var m = mins % 60;
		var dur = h > 0 ? (m > 0 ? h + "h " + m + "m" : h + "h") : m + "m";
		return dur + " " + suffix;
	}

	readonly property string eta: charging ? etaText(device?.timeToFull ?? 0, "to full")
		: onBattery ? etaText(device?.timeToEmpty ?? 0, "left")
		: ""

	// What the battery's tip says: the level, charging state, and UPower ETA when plausible.
	readonly property string summary: [percent + "%", full ? "Full" : charging ? "Charging" : "", eta].filter(t => t !== "").join(" · ")

	// The lowest level warned of: once at 10% and 5%, again after charging; UPower
	// takes over at 2%.
	property int warnedAt: 101
	// Asked once per plug-in / battery-care-off cycle when charging past 80%.
	property bool carePrompted: false

	// Safety-net fallback poll; udevadm monitor below handles kernel uevents immediately.
	Timer {
		interval: 30000
		running: root.present
		repeat: true
		triggeredOnStart: true
		onTriggered: statusFile.reload()
	}

	// Power supply uevents, as they come. Die with Quickshell so KillMode=process never orphans udevadm.
	Process {
		id: uevents
		running: root.present
		command: ["setpriv", "--pdeathsig", "TERM", "udevadm", "monitor", "--kernel", "--subsystem-match=power_supply"]
		stdout: SplitParser {
			onRead: line => {
				if (!line.includes("/power_supply/"))
					return;
				var m = line.match(/\/power_supply\/([^ \/]+) /);
				if (m && m[1] !== root.device?.nativePath) {
					chargerTypeFile.path = "/sys/class/power_supply/" + m[1] + "/type";
					chargerTypeFile.reload();
				}
				statusFile.reload();
			}
		}
		onExited: uRestart.start()
	}

	Timer {
		id: uRestart
		interval: 5000
		onTriggered: uevents.running = root.present
	}

	// A charger the battery does not follow: its word after all.
	Timer {
		id: plugSettle
		interval: 10000
		onTriggered: root.plugChanged = false
	}

	FileView {
		id: chargerTypeFile
		printErrors: false
		onLoaded: {
			var m = String(this.path).match(/\/power_supply\/([^\/]+)\/type$/);
			var kind = this.text().trim();
			if ((kind === "Mains" || kind.startsWith("USB")) && m) {
				chargerFile.path = "/sys/class/power_supply/" + m[1] + "/online";
				chargerFile.reload();
			}
		}
	}

	FileView {
		id: chargerFile
		printErrors: false
		onLoaded: {
			var guess = this.text().trim() === "1" ? "Charging" : "Discharging";
			if ((root.plugChanged ? root.guess : root.kernelStatus === "Discharging" ? "Discharging" : "Charging") === guess)
				return;
			if (!root.plugChanged)
				root.guessFrom = root.kernelStatus;
			root.guess = guess;
			root.plugChanged = true;
			plugSettle.restart();
		}
	}

	FileView {
		id: statusFile
		path: root.device ? "/sys/class/power_supply/" + root.device.nativePath + "/status" : ""
		printErrors: false
		onLoaded: {
			root.kernelStatus = this.text().trim();
			if (root.plugChanged && root.kernelStatus !== root.guessFrom)
				root.plugChanged = false;
		}
	}

	onPercentChanged: {
		root.warnLow();
		careCheck.restart();
	}
	onOnBatteryChanged: root.warnLow()
	onPluggedChanged: careCheck.restart()

	Connections {
		target: Modes
		function onBatteryCareSupportedChanged() { careCheck.restart(); }
		function onBatteryCareChanged() {
			if (Modes.batteryCare) {
				root.carePrompted = false;
				carePrompt.cancel();
			} else {
				careCheck.restart();
			}
		}
	}

	Timer {
		id: careCheck
		interval: 2000
		onTriggered: root.maybePromptBatteryCare()
	}

	CommandRunner {
		id: carePrompt
		onFinished: (code, out) => {
			if (code === 0 && out.trim() === "enable")
				Quickshell.execDetached([Commands.bin + "battery-care", "on"]);
		}
	}

	function maybePromptBatteryCare(): void {
		if (!root.present || !Modes.batteryCareSupported)
			return;
		if (Modes.batteryCare || (!root.plugged && root.percent < 75)) {
			root.carePrompted = false;
			return;
		}
		if (!root.plugged || root.percent < 80 || root.carePrompted || carePrompt.busy)
			return;
		root.carePrompted = true;
		carePrompt.run([
			"notify-send", "--app-name", "Battery",
			"-i", "battery-good-charging",
			"-A", "enable=Enable",
			"Battery care is off",
			"Battery is at " + root.percent + "% on AC. Enable charge limit to protect battery health?"
		]);
	}

	function warnLow(): void {
		if (!root.present || !root.onBattery) {
			root.warnedAt = 101;
			return;
		}
		for (const level of [5, 10]) {
			if (root.percent > level || level >= root.warnedAt)
				continue;
			root.warnedAt = level;
			// Critical at 5%: through do-not-disturb, and it stays.
			var critical = level === 5;
			Quickshell.execDetached(["notify-send", "--app-name", "Battery", "--urgency", critical ? "critical" : "normal",
				"Battery low", root.percent + "% left" + (critical ? ": plug in the charger" : "")]);
			return;
		}
	}

	// KillMode=process keeps child processes alive across quickshell restarts; stop udevadm cleanly.
	Component.onDestruction: {
		uRestart.stop();
		uevents.running = false;
	}
}
