pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import "widgets"

// What the session's scripts switched on, from their files in $XDG_RUNTIME_DIR,
// plus Focus mode, screen sharing (Hyprland), and night light (hyprsunset).
Singleton {
	id: root

	readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR")
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickshell"
	readonly property string debugStateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/shell-debug"

	// Focus: silences non-critical notifications and optionally dims other windows / blackens wallpaper.
	property bool focus: false
	property double focusFrom: 0
	property double focusUntil: 0
	property int focusLeft: 0
	readonly property bool focusWallpaper: focus && Prefs.values.focusWallpaper
	// Focus or screen share holds toasts back so people watching don't read them.
	readonly property bool quiet: focus || sharing

	onFocusChanged: {
		focusSave.restart();
		if (!focus) {
			focusUntil = 0;
			focusLeft = 0;
		}
		dimOthers(focus && Prefs.values.focusDim);
	}
	onFocusUntilChanged: focusSave.restart()

	function dimOthers(on: bool): void {
		Hypr.dispatch("function() require(\"hyprland.util\").focus_dim(" + (on ? "true" : "false") + ") end");
	}

	// On for `minutes` (fractional allowed), or until turned off with 0; `until` a time of its own instead.
	function focusFor(minutes: real, until: double): void {
		focusFrom = Date.now();
		focusUntil = until > 0 ? until : minutes > 0 ? focusFrom + Math.max(1000, Math.round(minutes * 60000)) : 0;
		focus = true;
		tickFocus();
	}

	function tickFocus(): void {
		if (focusUntil <= 0) {
			focusLeft = 0;
			return;
		}
		var left = Math.ceil((focusUntil - Date.now()) / 1000);
		if (left <= 0)
			focus = false;
		else
			focusLeft = Math.max(0, left);
	}

	// A time of day as the bar's clock writes it.
	function clockText(ms: double): string {
		return Qt.formatDateTime(new Date(ms), "hh:mm");
	}

	Timer {
		id: focusSave
		interval: 300
		onTriggered: focusFile.setText(JSON.stringify({ dnd: root.focus, from: root.focusFrom, until: root.focusUntil }))
	}
	FileView {
		id: focusFile
		path: root.stateDir + "/focus.json"
		blockLoading: true
		printErrors: false
	}
	Connections {
		target: Prefs.values
		function onFocusDimChanged() {
			if (root.focus)
				root.dimOthers(Prefs.values.focusDim);
		}
	}
	readonly property bool batteryCareSupported: batteryCareMarker.loaded
	readonly property bool batteryCare: batteryCareMarker.loaded && batteryCareMarker.state === "on"
	readonly property bool awake: awakeMarker.loaded
	readonly property bool debug: debugMarker.loaded
	readonly property var debugSummary: {
		if (!debugSummaryMarker.loaded || debugSummaryMarker.state === "")
			return ({ errors: 0, warnings: 0, unique: 0 });
		try {
			return JSON.parse(debugSummaryMarker.state) ?? ({ errors: 0, warnings: 0, unique: 0 });
		} catch (e) {
			return ({ errors: 0, warnings: 0, unique: 0 });
		}
	}
	readonly property int debugErrors: Number(debugSummary.errors) || 0
	readonly property int debugWarnings: Number(debugSummary.warnings) || 0
	readonly property int debugCount: debugErrors + debugWarnings
	readonly property bool recording: recordingMarker.loaded
	readonly property var recordingState: {
		var empty = { audio: false, mic: false, cam: false };
		if (!recordingStateMarker.loaded || recordingStateMarker.state === "")
			return empty;
		try {
			var parsed = JSON.parse(recordingStateMarker.state);
			return parsed && typeof parsed === "object" ? parsed : empty;
		} catch (e) {
			return empty;
		}
	}
	readonly property bool recordingAudio: recording ? !!recordingState.audio : Prefs.values.recordAudio
	readonly property bool recordingMic: recording ? !!recordingState.mic : Prefs.values.recordMic
	readonly property bool recordingCam: recording ? !!recordingState.cam : Prefs.values.recordCam
	readonly property bool recordingPortal: recording && recordingMarker.state.split("\n")[1] === "portal"
	readonly property string recordOverlayReq: overlayReqMarker.loaded ? overlayReqMarker.state : ""

	function saveRecordCam(posX: int, posY: int, w: int, h: int): void {
		var patch = {};
		if (posX >= 0 && posX <= 1000 && posY >= 0 && posY <= 1000) {
			patch.recordCamX = Math.round(posX);
			patch.recordCamY = Math.round(posY);
		}
		if (w >= 120 && h >= 120) {
			patch.recordCamW = Math.round(w);
			patch.recordCamH = Math.round(h);
		}
		if (Object.keys(patch).length > 0)
			Prefs.setMany(patch);
	}

	function answerRecordOverlay(text: string): void {
		overlayAnsFile.setText(text + "\n");
	}

	function startRecording(): void {
		var custom = Prefs.values.recordMode === "custom";
		var useCam = !custom && Prefs.values.recordCam;
		Commands.afterClose([
			Commands.libexec + "record-screen",
			custom ? "--custom" : "--screen",
			Prefs.values.recordAudio ? "--audio" : "--no-audio",
			Prefs.values.recordMic ? "--mic" : "--no-mic",
			useCam ? "--cam" : "--no-cam",
			"--cam-size=" + Prefs.values.recordCamW + "x" + Prefs.values.recordCamH
		]);
	}

	function stopRecording(): void {
		Commands.script("record-screen stop");
	}

	function setRecordSource(kind: string, on: bool): void {
		var key = kind === "audio" ? "recordAudio" : kind === "mic" ? "recordMic" : "recordCam";
		Prefs.set(key, on);
		if (recording)
			recordControl.run([Commands.libexec + "record-screen", "set", kind, on ? "on" : "off"]);
	}
	// "recording", "transcribing", or "" while it is off.
	readonly property string dictation: dictationMarker.loaded ? dictationMarker.state : ""
	// Rolling voice waveform timeline streamed by dictation-model.py while recording:
	// first token is a monotonic frame counter, followed by oldest->newest amplitude samples (0..1).
	readonly property var dictationWaveState: {
		if (dictation !== "recording" || !dictationBandsMarker.loaded || dictationBandsMarker.state === "")
			return { tick: 0, samples: [] };
		var parts = dictationBandsMarker.state.split(/\s+/);
		var tick = parseInt(parts[0], 10);
		if (!isFinite(tick))
			return { tick: 0, samples: [] };
		var samples = parts.slice(1).map(v => {
			var n = Number(v);
			return isFinite(n) ? Math.max(0, Math.min(1, n)) : 0;
		});
		return { tick: tick, samples: samples };
	}
	readonly property int dictationWaveTick: dictationWaveState.tick
	readonly property var dictationWave: dictationWaveState.samples
	property int screencasts: 0
	// A screenshot is a capture too, over in a moment: a share is one that lasts a second.
	// Hyprland ends and restarts a share whose screen stands still: a gap under half a second is none.
	property bool sharing: false
	// An app holding the camera open, two looks in a row (a browser opens it a moment to list it).
	// Nothing tells when, so it is looked for only during a call.
	property bool camera: false
	readonly property bool inCall: Audio.micInUse || sharing
	readonly property bool capturing: screencasts > 0
	onCapturingChanged: {
		if (!capturing) {
			shareGap.restart();
		} else {
			shareGap.stop();
			if (!sharing && !shareStart.running)
				shareStart.start();
		}
	}
	// The countdown of ~/.local/libexec/hal/timer: seconds left, 0 while off.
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
			// Round up sub-millisecond remainders so Timer.interval (int) never truncates to 0 ms.
			timerTick.interval = Math.ceil(ms % 1000) || 1000;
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
	readonly property int nightLightNeutral: 6000
	readonly property int nightLightWeakest: 5500
	readonly property int nightLightStrongest: 2500
	readonly property int nightLightRampSec: 15
	readonly property int defaultNightLightKelvin: 4500
	property int nightLightKelvin: defaultNightLightKelvin
	property int nightLightCurrentKelvin: nightLightNeutral
	readonly property int nightLightStrength: Math.round((nightLightWeakest - nightLightKelvin) / ((nightLightWeakest - nightLightStrongest) / 100))
	// Canonical "HH:MM" schedule times (zero-padded); hyprsunset.conf.example's by default.
	readonly property string defaultNightStart: "20:00"
	readonly property string defaultDayStart: "06:00"
	property string nightStart: defaultNightStart
	property string dayStart: defaultDayStart
	// hyprsunset reads its schedule only at start, and restarting passes through neutral:
	// wait until neutral (or restart immediately when already off).
	property bool reloadPending: false
	property int rampFrom: nightLightNeutral
	property int rampTo: nightLightNeutral
	property bool rampTargetOn: false
	property double rampStartMs: 0
	property int rampDurationMs: nightLightRampSec * 1000
	property string lastScheduleTrigger: ""

	function padClock(hhmm: string): string {
		var m = String(hhmm ?? "").trim().match(/^(\d{1,2}):(\d{1,2})$/);
		if (!m)
			return "";
		var h = parseInt(m[1], 10);
		var min = parseInt(m[2], 10);
		if (h < 0 || h > 23 || min < 0 || min > 59)
			return "";
		return String(h).padStart(2, "0") + ":" + String(min).padStart(2, "0");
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

	function setSchedule(on: string, off: string): bool {
		var start = padClock(on);
		var end = padClock(off);
		if (start === "" || end === "")
			return false;
		nightStart = start;
		dayStart = end;
		writeNightLightConfig();
		return true;
	}

	function readNightLight(): void {
		if (!nightLightQuery.running)
			nightLightQuery.running = true;
	}

	// Single-flight hyprsunset command: slider drags and ramp steps coalesce to the latest value.
	function sendNightLight(cmd: string): void {
		nightLightApply.run(["sh", "-c", cmd]);
	}

	function secondsOfDay(hhmm: string): int {
		var parts = hhmm.split(":").map(Number);
		return (parts[0] || 0) * 3600 + (parts[1] || 0) * 60;
	}

	// Milliseconds until the next scheduled night-light ramp trigger (always > 0).
	function nextRampMs(now: date): int {
		var sec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds();
		var ms = now.getMilliseconds();
		var nightAt = (secondsOfDay(nightStart) - nightLightRampSec + 86400) % 86400;
		var dayAt = (secondsOfDay(dayStart) - nightLightRampSec + 86400) % 86400;
		var toNight = ((nightAt - sec + 86400) % 86400) * 1000 - ms;
		var toDay = ((dayAt - sec + 86400) % 86400) * 1000 - ms;
		if (toNight <= 0)
			toNight += 86400000;
		if (toDay <= 0)
			toDay += 86400000;
		return Math.min(toNight, toDay);
	}

	function startNightLightRamp(toOn: bool, durationMs: int): void {
		var targetK = toOn ? nightLightKelvin : nightLightNeutral;
		nightLight = toOn;
		rampFrom = nightLightCurrentKelvin;
		rampTo = targetK;
		rampTargetOn = toOn;
		rampStartMs = Date.now();
		rampDurationMs = durationMs;
		if (rampFrom === rampTo) {
			nightLightRamp.stop();
			sendNightLight(toOn ? "hyprctl hyprsunset temperature " + targetK
				: "hyprctl hyprsunset temperature 6000 && hyprctl hyprsunset identity");
			reloadIfNeutral();
			return;
		}
		nightLightRamp.restart();
		stepNightLightRamp();
	}

	function stepNightLightRamp(): void {
		var t = Math.min(1, (Date.now() - rampStartMs) / Math.max(1, rampDurationMs));
		var eased = t * t * (3 - 2 * t);
		var k = Math.round(rampFrom + (rampTo - rampFrom) * eased);
		if (t >= 1) {
			nightLightRamp.stop();
			nightLightCurrentKelvin = rampTo;
			sendNightLight(rampTargetOn ? "hyprctl hyprsunset temperature " + rampTo
				: "hyprctl hyprsunset temperature 6000 && hyprctl hyprsunset identity");
			reloadIfNeutral();
			return;
		}
		if (k !== nightLightCurrentKelvin) {
			nightLightCurrentKelvin = k;
			sendNightLight("hyprctl hyprsunset temperature " + k);
		}
	}

	Timer {
		id: nightLightRamp
		interval: 250
		repeat: true
		onTriggered: root.stepNightLightRamp()
	}

	// Shared 1 Hz clock: ticks Focus countdown and triggers scheduled night-light ramps.
	property bool nightLightQueried: false

	Connections {
		target: Panels
		function onNowChanged() {
			root.tickFocus();
			if (!root.nightLightQueried)
				return;
			var now = Panels.now;
			var sec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds();
			var dayPrefix = now.getFullYear() + "-" + now.getMonth() + "-" + now.getDate() + ":";
			var nightAt = (root.secondsOfDay(root.nightStart) - root.nightLightRampSec + 86400) % 86400;
			var dayAt = (root.secondsOfDay(root.dayStart) - root.nightLightRampSec + 86400) % 86400;
			var inNight = nightAt < dayAt ? (sec >= nightAt && sec < dayAt) : (sec >= nightAt || sec < dayAt);
			if (inNight && !root.nightLight && root.lastScheduleTrigger !== dayPrefix + "night") {
				root.lastScheduleTrigger = dayPrefix + "night";
				root.startNightLightRamp(true, root.nightLightRampSec * 1000);
			} else if (!inNight && root.nightLight && root.lastScheduleTrigger !== dayPrefix + "day") {
				root.lastScheduleTrigger = dayPrefix + "day";
				root.startNightLightRamp(false, root.nightLightRampSec * 1000);
			}
		}
	}

	CommandRunner {
		id: nightLightApply
	}

	// Until the schedule's next change, fading smoothly so the eyes adapt.
	function toggleNightLight(): void {
		startNightLightRamp(!nightLight, nightLightRampSec * 1000);
	}

	// On at once when dragging the slider; kept for the schedule once the slider rests.
	function setNightLightKelvin(kelvin: int): void {
		if (kelvin === nightLightKelvin && nightLight && !nightLightRamp.running)
			return;
		nightLightRamp.stop();
		nightLight = true;
		nightLightKelvin = kelvin;
		nightLightCurrentKelvin = kelvin;
		sendNightLight("hyprctl hyprsunset temperature " + kelvin);
		nightLightSave.restart();
	}

	function resetNightLightKelvin(): void {
		if (nightLightKelvin === defaultNightLightKelvin)
			return;
		if (nightLight) {
			setNightLightKelvin(defaultNightLightKelvin);
		} else {
			nightLightKelvin = defaultNightLightKelvin;
			writeNightLightConfig();
		}
	}

	function reloadIfNeutral(): void {
		if (!reloadPending || nightLight || nightLightRamp.running)
			return;
		reloadPending = false;
		nightLightApply.run(["systemctl", "--user", "try-restart", "hyprsunset.service"]);
	}

	Process {
		id: nightLightQuery
		command: ["hyprctl", "hyprsunset", "temperature"]
		onExited: root.nightLightQueried = true
		stdout: StdioCollector {
			onStreamFinished: {
				root.nightLightQueried = true;
				if (nightLightRamp.running)
					return;
				var k = parseInt(this.text);
				if (!isNaN(k)) {
					root.nightLightCurrentKelvin = k;
					root.nightLight = k < root.nightLightNeutral;
				}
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
		onLoadFailed: state = ""
	}

	CommandRunner {
		id: recordControl
		mode: "queue"
	}

	Marker { id: awakeMarker; path: root.runDir + "/awake_inhibit.pid" }
	Marker { id: recordingMarker; path: root.runDir + "/recording_status" }
	Marker { id: recordingStateMarker; path: root.runDir + "/recording_state" }
	Marker { id: overlayReqMarker; path: root.runDir + "/record_overlay_req" }
	Marker {
		id: camSavedMarker
		path: root.runDir + "/record_cam_saved"
		onStateChanged: {
			var m = /^(\d+)\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)$/.exec(state);
			if (m && Math.abs(Date.now() - parseInt(m[5]) / 1000) < 10000)
				root.saveRecordCam(parseInt(m[1]), parseInt(m[2]), parseInt(m[3]), parseInt(m[4]));
		}
	}
	Marker { id: dictationMarker; path: root.runDir + "/dictation" }
	Marker { id: dictationBandsMarker; path: root.runDir + "/dictation_bands" }
	Marker { id: batteryCareMarker; path: root.runDir + "/battery_care" }
	Marker { id: debugMarker; path: root.runDir + "/shell_debug" }
	Marker { id: debugSummaryMarker; path: root.debugStateDir + "/summary.json" }

	FileView {
		id: overlayAnsFile
		path: root.runDir + "/record_overlay_ans"
		printErrors: false
	}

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
		var saved = null;
		try {
			saved = JSON.parse(focusFile.text());
		} catch (e) {}
		if (saved && saved.dnd && (saved.until === 0 || saved.until > Date.now())) {
			focusFrom = Number(saved.from) || 0;
			focusUntil = Number(saved.until) || 0;
			focus = true;
			tickFocus();
		} else {
			dimOthers(false);
		}
		Quickshell.execDetached([Commands.libexec + "battery-care", "--sync"]);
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
		onTriggered: Quickshell.execDetached(["sh", "-c", '[ -x "$1" ] && exec "$1"', "sh", Commands.localBin + "ghostty-effects"])
	}
}
