pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick
import "BatteryModel.js" as BatteryModel
import "widgets"

Singleton {
	id: root

	readonly property var device: UPower.devices.values.find(d => d.isLaptopBattery && d.isPresent) ?? null
	readonly property bool present: device !== null
	readonly property int percent: device ? Math.round(device.percentage * 100) : 0
	// The kernel's word, read here: plugging in a charger can come with no event at all,
	// and UPower then only notices at its next poll, half a minute on.
	property string kernelStatus: ""
	// True when any system Mains/USB* power supply reports online == 1.
	property bool chargerOnline: false
	// The charger's uevent comes at once; the battery's status ~2.3 s later and UPower's
	// ~3 s (2026-11-18). Hold "Discharging" right after an unplug until the battery catches up.
	property bool unplugSettling: false
	readonly property string status: BatteryModel.deriveStatus(kernelStatus, chargerOnline, unplugSettling)
	readonly property bool full: status === "Full"
	readonly property bool charging: status === "Charging"
	readonly property bool onBattery: !chargerOnline && status === "Discharging"
	// On the charger, battery care's "Not charging" too: the charger's event shows at once.
	readonly property bool plugged: chargerOnline || charging || full || status === "Not charging"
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
		onTriggered: root.probePower()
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
				root.probePower();
			}
		}
		onExited: uRestart.start()
	}

	Timer {
		id: uRestart
		interval: 5000
		onTriggered: uevents.running = root.present
	}

	// A charger unplug the battery does not follow: its word after all.
	Timer {
		id: unplugSettle
		interval: 10000
		onTriggered: root.unplugSettling = false
	}

	// Absorb brief USB-C PD renegotiation dropouts before firing a low-battery alert.
	Timer {
		id: lowWarnTimer
		interval: BatteryModel.LOW_WARN_SETTLE_MS
		onTriggered: root.emitLowWarning()
	}

	CommandRunner {
		id: powerProbe
		mode: "latest"
		onFinished: (code, out) => {
			if (code !== 0 || !root.present)
				return;
			var sample = BatteryModel.parseProbe(out);
			var next = BatteryModel.stepUnplugSettle(
				root.chargerOnline, sample.chargerOnline, sample.kernelStatus, root.unplugSettling
			);
			// Order updates so derived status/onBattery never flicker through an intermediate state.
			if (sample.chargerOnline) {
				root.chargerOnline = true;
				root.unplugSettling = false;
				root.kernelStatus = sample.kernelStatus;
			} else {
				root.unplugSettling = next.settling;
				root.kernelStatus = sample.kernelStatus;
				root.chargerOnline = false;
			}
			if (next.timer === "restart")
				unplugSettle.restart();
			else if (next.timer === "stop")
				unplugSettle.stop();
		}
	}

	function probePower(): void {
		if (!root.present)
			return;
		var script =
			'online=0\n' +
			'for d in /sys/class/power_supply/*; do\n' +
			'  [ -r "$d/type" ] && [ -r "$d/online" ] || continue\n' +
			'  t=""; IFS= read -r t < "$d/type" 2>/dev/null\n' +
			'  case "$t" in\n' +
			'    Mains|USB*)\n' +
			'      s=""; [ -r "$d/scope" ] && IFS= read -r s < "$d/scope" 2>/dev/null\n' +
			'      [ "$s" = "Device" ] && continue\n' +
			'      o=""; IFS= read -r o < "$d/online" 2>/dev/null\n' +
			'      [ "$o" = 1 ] && { online=1; break; }\n' +
			'      ;;\n' +
			'  esac\n' +
			'done\n' +
			'st=""\n' +
			'[ -n "$1" ] && [ -r "/sys/class/power_supply/$1/status" ] && IFS= read -r st < "/sys/class/power_supply/$1/status" 2>/dev/null\n' +
			'printf "%s\\n%s\\n" "$online" "$st"\n';
		powerProbe.run(["sh", "-c", script, "sh", root.device ? root.device.nativePath : ""], { key: "probe" });
	}

	onDeviceChanged: {
		if (root.present)
			root.probePower();
	}
	onPresentChanged: root.syncLowWarning()
	onPercentChanged: {
		root.syncLowWarning();
		careCheck.restart();
	}
	onOnBatteryChanged: root.syncLowWarning()
	onChargerOnlineChanged: root.syncLowWarning()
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
				Quickshell.execDetached([Commands.libexec + "battery-care", "on"]);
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

	function syncLowWarning(): void {
		if (!root.present || !root.onBattery || root.chargerOnline) {
			lowWarnTimer.stop();
			if (root.present)
				root.warnedAt = BatteryModel.rearmWarnedAt(root.percent, root.warnedAt);
			else
				root.warnedAt = 101;
			return;
		}
		var level = BatteryModel.pendingLowLevel(root.present, root.onBattery, root.chargerOnline, root.percent, root.warnedAt);
		if (level > 0) {
			if (!lowWarnTimer.running)
				lowWarnTimer.start();
		} else {
			lowWarnTimer.stop();
		}
	}

	function emitLowWarning(): void {
		var level = BatteryModel.pendingLowLevel(root.present, root.onBattery, root.chargerOnline, root.percent, root.warnedAt);
		if (level === 0)
			return;
		root.warnedAt = level;
		// Critical at 5%: through do-not-disturb, and it stays.
		var critical = level === 5;
		Quickshell.execDetached(["notify-send", "--app-name", "Battery", "--urgency", critical ? "critical" : "normal",
			"Battery low", root.percent + "% left" + (critical ? ": plug in the charger" : "")]);
	}

	// KillMode=process keeps child processes alive across quickshell restarts; stop udevadm cleanly.
	Component.onDestruction: {
		uRestart.stop();
		unplugSettle.stop();
		lowWarnTimer.stop();
		powerProbe.cancel();
		uevents.running = false;
	}
}
