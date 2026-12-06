pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick

// What the session's scripts switched on, from their files in $XDG_RUNTIME_DIR,
// plus screen sharing (Hyprland) and night light (hyprsunset).
Singleton {
	id: root

	readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR")
	readonly property bool batteryCareSupported: batteryCareMarker.loaded
	readonly property bool batteryCare: batteryCareMarker.loaded && batteryCareMarker.state === "on"
	// The NVIDIA GPU of the next boot (`dgpu`); only where it can be switched.
	readonly property bool dgpuSupported: dgpuMarker.loaded
	readonly property bool dgpuOff: dgpuMarker.loaded && dgpuMarker.state === "off"
	readonly property bool awake: awakeMarker.loaded
	readonly property bool recording: recordingMarker.loaded
	// "recording", "transcribing", or "" while it is off.
	readonly property string dictation: dictationMarker.loaded ? dictationMarker.state : ""
	property int screencasts: 0
	// A screenshot is a capture too, over in a moment: a share is one that lasts a second.
	// Hyprland ends and restarts a share whose screen stands still: a gap under half a second is none.
	property bool sharing: false
	// An app holding the camera open, two looks in a row (a browser opens it a moment to list it).
	// Nothing tells when, so it is looked for only during a call.
	property bool camera: false
	readonly property bool inCall: Audio.micInUse || sharing
	// The launcher's list of windows captures them, which is no sharing. Hyprland calls a
	// capture over half a second after its last frame, so that long past the list too.
	readonly property bool listingWindows: windowsOpen || windowsLeft.running
	readonly property bool windowsOpen: Panels.active === "launcher" && Panels.mode === "windows"
	onWindowsOpenChanged: {
		if (!windowsOpen)
			windowsLeft.restart();
	}
	readonly property bool capturing: screencasts > 0 && !listingWindows
	onCapturingChanged: {
		if (!capturing) {
			shareGap.restart();
		} else {
			shareGap.stop();
			if (!sharing && !shareStart.running)
				shareStart.start();
		}
	}
	// The countdown of ~/.local/bin/timer: seconds left, 0 while off.
	readonly property real timerStart: timerMarker.loaded ? timerMarker.start : 0
	readonly property real timerEnd: timerMarker.loaded ? timerMarker.end : 0
	property int timerLeft: 0
	readonly property bool timerActive: timerLeft > 0
	readonly property real timerFraction: timerEnd > timerStart ? timerLeft / (timerEnd - timerStart) : 0
	// Just started, or a minute to go: said once over a fullscreen window too (Osd).
	signal timerMoment()

	function timerText(s: int): string {
		var h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60;
		var pad = n => (n < 10 ? "0" : "") + n;
		return (h > 0 ? h + ":" + pad(m) : m) + ":" + pad(s % 60);
	}

	function tickTimer(): void {
		var ms = timerEnd * 1000 - Date.now();
		var left = Math.max(0, Math.ceil(ms / 1000));
		if (left === 60 && timerLeft > 60 && timerEnd - timerStart > 120)
			timerMoment();
		timerLeft = left;
		if (left > 0) {
			timerTick.interval = ms % 1000 || 1000;
			timerTick.restart();
		}
	}

	onTimerEndChanged: {
		tickTimer();
		if (timerLeft > 0 && Date.now() / 1000 - timerStart < 5)
			timerMoment();
	}

	property bool nightLight: false
	// What the schedule turns it on at (hyprsunset.conf): 5500 K weakest (0%), 2500 K strongest (100%).
	readonly property int nightLightWeakest: 5500
	readonly property int nightLightStrongest: 2500
	property int nightLightKelvin: 4500
	readonly property int nightLightStrength: Math.round((nightLightWeakest - nightLightKelvin) / ((nightLightWeakest - nightLightStrongest) / 100))
	// Canonical "HH:MM" schedule times (zero-padded); hyprsunset.conf.example's by default.
	readonly property string defaultNightStart: "20:00"
	readonly property string defaultDayStart: "06:00"
	property string nightStart: defaultNightStart
	property string dayStart: defaultDayStart
	// hyprsunset reads its schedule only at start, and restarting passes through neutral:
	// wait until neutral (or restart immediately when already off).
	property bool reloadPending: false

	function padClock(hhmm: string): string {
		var [h, m] = hhmm.split(":").map(Number);
		return String(h).padStart(2, "0") + ":" + String(m).padStart(2, "0");
	}

	function kelvinFor(percent: real): int {
		var k = nightLightWeakest - percent / 100 * (nightLightWeakest - nightLightStrongest);
		return Math.max(nightLightStrongest, Math.min(nightLightWeakest, Math.round(k / 100) * 100));
	}

	function writeNightLightConfig(): void {
		nightLightConfig.setText(
			"max-gamma = 150\n\n"
			+ "profile {\n    time = " + dayStart + "\n    identity = true\n}\n\n"
			+ "profile {\n    time = " + nightStart + "\n    temperature = " + nightLightKelvin + "\n}\n"
		);
		reloadPending = true;
		reloadIfNeutral();
	}

	function setSchedule(on: string, off: string): void {
		nightStart = padClock(on);
		dayStart = padClock(off);
		writeNightLightConfig();
	}

	function readNightLight(): void {
		if (!nightLightQuery.running)
			nightLightQuery.running = true;
	}

	// Single-flight hyprsunset command: slider drags coalesce to the latest value.
	property string nightLightPending: ""

	function applyNightLight(): void {
		var cmd = nightLight ? "hyprctl hyprsunset temperature " + nightLightKelvin
			: "hyprctl hyprsunset temperature 6000 && hyprctl hyprsunset identity";
		if (nightLightApply.running) {
			nightLightPending = cmd;
			return;
		}
		nightLightApply.command = ["sh", "-c", cmd];
		nightLightApply.running = true;
	}

	Process {
		id: nightLightApply
		onExited: {
			if (root.nightLightPending !== "") {
				var next = root.nightLightPending;
				root.nightLightPending = "";
				command = ["sh", "-c", next];
				running = true;
			}
		}
	}

	// Until the schedule's next change.
	function toggleNightLight(): void {
		nightLight = !nightLight;
		applyNightLight();
		reloadIfNeutral();
	}

	// On at once; kept for the schedule once the slider rests.
	function setNightLightKelvin(kelvin: int): void {
		if (kelvin === nightLightKelvin && nightLight)
			return;
		nightLight = true;
		nightLightKelvin = kelvin;
		applyNightLight();
		nightLightSave.restart();
	}

	function reloadIfNeutral(): void {
		if (!reloadPending || nightLight)
			return;
		reloadPending = false;
		Quickshell.execDetached(["systemctl", "--user", "try-restart", "hyprsunset.service"]);
	}

	Process {
		id: nightLightQuery
		command: ["hyprctl", "hyprsunset", "temperature"]
		stdout: StdioCollector {
			onStreamFinished: {
				root.nightLight = parseInt(this.text) < 6000;
				root.reloadIfNeutral();
			}
		}
	}

	Timer {
		id: shareStart
		interval: 1000
		onTriggered: root.sharing = true
	}

	Timer {
		id: shareGap
		interval: 500
		onTriggered: {
			shareStart.stop();
			root.sharing = false;
		}
	}

	// On each whole second left.
	Timer {
		id: timerTick
		onTriggered: root.tickTimer()
	}

	Timer {
		running: root.inCall
		interval: 2000
		repeat: true
		triggeredOnStart: true
		onTriggered: {
			if (!cameraLook.running)
				cameraLook.running = true;
		}
		onRunningChanged: {
			if (!running) {
				cameraLook.seen = 0;
				root.camera = false;
			}
		}
	}

	Process {
		id: cameraLook
		property int seen: 0
		command: ["sh", "-c", "fuser -s /dev/video*"]
		onExited: code => {
			seen = code === 0 ? seen + 1 : 0;
			root.camera = root.inCall && seen >= 2;
		}
	}

	Timer {
		id: windowsLeft
		interval: 600
	}

	FileView {
		id: nightLightConfig
		path: (Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config") + "/hypr/hyprsunset.conf"
		blockLoading: true
		printErrors: false
		// In place: it may be a link into the machine's own files.
		atomicWrites: false
		onLoaded: {
			var found = /temperature\s*=\s*(\d+)/.exec(text());
			if (found)
				root.nightLightKelvin = parseInt(found[1]);
			for (const p of text().match(/profile\s*\{[^}]*\}/g) ?? []) {
				var time = /time\s*=\s*([0-9]{1,2}:[0-9]{2})/.exec(p);
				if (time && /identity\s*=\s*true/.test(p))
					root.dayStart = root.padClock(time[1]);
				else if (time)
					root.nightStart = root.padClock(time[1]);
			}
		}
	}

	Timer {
		id: nightLightSave
		interval: 500
		onTriggered: root.writeNightLightConfig()
	}

	component Marker: FileView {
		property string state: ""
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: state = text().trim()
	}

	Marker { id: awakeMarker; path: root.runDir + "/awake_inhibit.pid" }
	Marker { id: recordingMarker; path: root.runDir + "/recording_status" }
	Marker { id: dictationMarker; path: root.runDir + "/dictation" }
	Marker { id: batteryCareMarker; path: root.runDir + "/battery_care" }
	Marker { id: dgpuMarker; path: "/var/lib/dgpu/mode" }

	Marker {
		id: timerMarker
		property real start: 0
		property real end: 0
		path: root.runDir + "/timer"
		onLoaded: {
			var t = text().trim().split(" ");
			start = Number(t[0]) || 0;
			end = Number(t[1]) || 0;
		}
	}

	// UPower keeps the charge limit across reboots; the marker is per session.
	Component.onCompleted: {
		Quickshell.execDetached([Commands.bin + "battery-care", "--sync"]);
		readNightLight();
	}

	Connections {
		target: Hyprland
		function onRawEvent(ev) {
			if (ev.name !== "screencastv2")
				return;
			var on = String(ev.data ?? "").split(",")[0] === "1";
			root.screencasts = Math.max(0, root.screencasts + (on ? 1 : -1));
		}
	}

	// Ghostty's effects follow the power source (Battery's fast uevent path, not slow UPower).
	Connections {
		target: Battery
		function onOnBatteryChanged() { effectsSync.restart(); }
	}

	Timer {
		id: effectsSync
		running: true
		onTriggered: Quickshell.execDetached([Commands.bin + "ghostty-effects"])
	}
}
