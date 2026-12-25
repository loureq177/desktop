import ".."
import "../widgets"
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Unified Wayland ext-session-lock-v1 lock screen backed by the generative ScreensaverCanvas
// (with a plain dark surface fallback when screensavers are disabled or fail to load),
// bottom-left shared CornerClock, battery DPMS power-off after 15 s idle, and a centered Squircle.
Scope {
	id: root

	property bool lockActive: false
	// Choreographed transition channels: backdrop dissolve and staggered UI glide.
	property real bgFade: 0
	property real uiFade: 0
	property bool unlocking: false
	property string password: ""
	property string pendingSecret: ""
	property bool checking: false
	property bool errorPulse: false
	property string errorText: ""
	property bool capsLock: false
	property real shakeX: 0
	property int activeDots: 0
	property int nextDotId: 1
	property double lockedAt: 0
	property string pamConfig: "quickshell"
	property int commitBump: 0
	property int resumeRefocusStep: 0
	property bool inputRevealed: false
	property bool timedOut: false
	readonly property int batteryDpmsDelayMs: 15000
	readonly property bool useScreensaver: Prefs.values.screensaverEnabled
	readonly property bool batteryDpmsEligible: lockActive && !checking && !unlocking && Battery.present && Battery.onBattery
	readonly property var resumeRefocusDelays: [150, 450, 1200]
	readonly property bool inputOpen: inputRevealed || activeDots > 0 || checking || unlocking || errorText !== ""
	readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))

	signal refocusRequested()

	ListModel {
		id: dotModel
	}

	function refreshCapsLock(): void {
		capsProc.run();
	}

	function clearDots(): void {
		var changed = false;
		for (var i = 0; i < dotModel.count; i++) {
			if (!dotModel.get(i).leaving) {
				dotModel.setProperty(i, "leaving", true);
				changed = true;
			}
		}
		activeDots = 0;
		if (changed)
			pruneDots.restart();
	}

	function resetDotsNow(): void {
		pruneDots.stop();
		dotModel.clear();
		activeDots = 0;
	}

	function anim(factor: real): int {
		return Math.max(1, Math.round(Theme.animNormal * factor));
	}

	function triggerShake(): void {
		shakeAnim.restart();
	}

	function lockImmediately(removeBootMarker: bool): void {
		if (removeBootMarker)
			Quickshell.execDetached(["rm", "-f", root.runtimeDir + "/quickshell-lock-on-start"]);
		if (Panels.locked || root.lockActive)
			return;
		Panels.lockScreen(true);
	}

	function wakeLockDisplay(dispatchWake: bool): void {
		if (!Panels.lockDisplayOff)
			return;
		Panels.lockDisplayOff = false;
		if (dispatchWake)
			Hypr.wakeDisplays();
	}

	function scheduleBatteryDpms(): void {
		if (root.batteryDpmsEligible && !Panels.lockDisplayOff)
			batteryDpmsTimer.restart();
		else
			batteryDpmsTimer.stop();
	}

	function noteLockActivity(): void {
		if (!root.lockActive || root.unlocking)
			return;
		root.wakeLockDisplay(true);
		root.scheduleBatteryDpms();
	}

	function requestRefocus(fromResume: bool): void {
		if (!root.lockActive)
			return;
		root.commitBump = root.commitBump === 0 ? 1 : 0;
		root.refreshCapsLock();
		root.refocusRequested();
		if (fromResume) {
			// after_sleep_cmd already runs workspaces.wake(true); only sync state and arm battery DPMS.
			root.wakeLockDisplay(false);
			root.scheduleBatteryDpms();
			root.resumeRefocusStep = 0;
			resumeRefocusTimer.interval = root.resumeRefocusDelays[0];
			resumeRefocusTimer.restart();
		}
	}

	function revealInput(): void {
		if (checking || unlocking || !lockActive)
			return;
		errorClearTimer.stop();
		errorText = "";
		errorPulse = false;
		inputRevealed = true;
		inputIdleTimer.restart();
	}

	function appendText(str: string): void {
		if (checking || unlocking || !lockActive || str === "")
			return;
		var room = 128 - password.length;
		if (room <= 0)
			return;
		var chunk = str.slice(0, room);
		inputIdleTimer.stop();
		errorClearTimer.stop();
		errorText = "";
		errorPulse = false;
		inputRevealed = true;
		password += chunk;
		for (var i = 0; i < chunk.length; i++) {
			dotModel.append({ uid: nextDotId++, slot: activeDots, leaving: false });
			activeDots += 1;
		}
	}

	function backspace(): void {
		if (checking || unlocking || !lockActive)
			return;
		if (password.length === 0) {
			if (inputRevealed)
				inputIdleTimer.restart();
			return;
		}
		password = password.slice(0, -1);
		for (var i = dotModel.count - 1; i >= 0; i--) {
			if (!dotModel.get(i).leaving) {
				dotModel.setProperty(i, "leaving", true);
				activeDots = Math.max(0, activeDots - 1);
				pruneDots.restart();
				break;
			}
		}
		if (activeDots === 0)
			inputIdleTimer.restart();
	}

	function clearInput(): void {
		if (checking || unlocking || !lockActive)
			return;
		inputIdleTimer.stop();
		errorClearTimer.stop();
		inputRevealed = false;
		password = "";
		errorText = "";
		errorPulse = false;
		clearDots();
	}

	function showError(msg: string): void {
		inputIdleTimer.stop();
		inputRevealed = false;
		errorText = msg;
		errorPulse = true;
		clearDots();
		triggerShake();
		errorClearTimer.restart();
		root.scheduleBatteryDpms();
	}

	function submit(): void {
		if (checking || unlocking || !lockActive || password === "")
			return;
		batteryDpmsTimer.stop();
		inputIdleTimer.stop();
		errorClearTimer.stop();
		inputRevealed = false;
		checking = true;
		errorText = "";
		errorPulse = false;
		pendingSecret = password;
		password = "";
		pamTimeout.restart();
		if (!pam.start()) {
			pamTimeout.stop();
			checking = false;
			pendingSecret = "";
			showError("Authentication unavailable");
		}
	}

	function unlockSuccess(): void {
		batteryDpmsTimer.stop();
		root.wakeLockDisplay(true);
		pamTimeout.stop();
		inputIdleTimer.stop();
		errorClearTimer.stop();
		resumeRefocusTimer.stop();
		inputRevealed = false;
		checking = false;
		unlocking = true;
		pendingSecret = "";
		password = "";
		errorText = "";
		errorPulse = false;
		Quickshell.execDetached(["rm", "-f", root.runtimeDir + "/quickshell-locked"]);
		lockInAnim.stop();
		unlockOutAnim.restart();
	}

	function engageLock(instant: bool): void {
		batteryDpmsTimer.stop();
		Panels.lockDisplayOff = false;
		unlockOutAnim.stop();
		lockInAnim.stop();
		pamTimeout.stop();
		inputIdleTimer.stop();
		errorClearTimer.stop();
		resumeRefocusTimer.stop();
		root.inputRevealed = false;
		root.password = "";
		root.pendingSecret = "";
		root.checking = false;
		root.unlocking = false;
		root.errorText = "";
		root.errorPulse = false;
		root.shakeX = 0;
		root.bgFade = instant ? 1 : 0;
		root.uiFade = instant ? 1 : 0;
		root.lockedAt = Date.now();
		root.resetDotsNow();
		root.lockActive = true;
		root.refreshCapsLock();
		root.scheduleBatteryDpms();
		Quickshell.execDetached(["sh", "-c", 'printf "1\\n" > "$1"', "sh", root.runtimeDir + "/quickshell-locked"]);
		if (!instant)
			lockInAnim.restart();
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				var instant = Panels.instantLock;
				Panels.instantLock = false;
				root.engageLock(instant);
			} else if (root.lockActive && !unlockOutAnim.running) {
				root.unlockSuccess();
			}
		}
		function onRelock(instant) {
			if (root.unlocking || !root.lockActive)
				root.engageLock(!!instant);
		}
		function onLockRefocus() {
			root.requestRefocus(true);
		}
	}

	Connections {
		target: Battery
		function onOnBatteryChanged() {
			if (!root.lockActive)
				return;
			if (!Battery.present || !Battery.onBattery) {
				batteryDpmsTimer.stop();
				root.wakeLockDisplay(true);
			} else {
				root.scheduleBatteryDpms();
			}
		}
	}

	Timer {
		id: batteryDpmsTimer
		interval: root.batteryDpmsDelayMs
		onTriggered: {
			if (!root.batteryDpmsEligible || Panels.lockDisplayOff)
				return;
			Panels.lockDisplayOff = true;
			Hypr.dpmsOff();
		}
	}

	// Clean lock-in: screensaver backdrop eases in smoothly, followed briefly by corner HUD.
	ParallelAnimation {
		id: lockInAnim
		onRunningChanged: System.boostGpu("lock-in", running)
		NumberAnimation {
			target: root
			property: "bgFade"
			to: 1
			duration: root.anim(0.78)
			easing.type: Easing.OutCubic
		}
		SequentialAnimation {
			PauseAnimation { duration: root.anim(0.11) }
			NumberAnimation {
				target: root
				property: "uiFade"
				to: 1
				duration: root.anim(0.67)
				easing.type: Easing.OutCubic
			}
		}
	}

	// Crisp unlock: HUD & pill dissolve smoothly as the backdrop releases straight into desktop.
	ParallelAnimation {
		id: unlockOutAnim
		onRunningChanged: System.boostGpu("lock-out", running)
		NumberAnimation {
			target: root
			property: "uiFade"
			to: 0
			duration: root.anim(0.39)
			easing.type: Easing.OutCubic
		}
		NumberAnimation {
			target: root
			property: "bgFade"
			to: 0
			duration: Theme.animFast
			easing.type: Easing.OutCubic
		}
		onFinished: {
			if (root.bgFade <= 0.001) {
				root.lockActive = false;
				root.unlocking = false;
				root.resetDotsNow();
				Panels.lockDisplayOff = false;
				Panels.locked = false;
			}
		}
	}
	Component.onCompleted: {
		var boot = bootLockSentinel.text().trim() !== "";
		var relock = lockedSentinel.text().trim() !== "";
		if (boot || relock)
			root.lockImmediately(boot);
	}
	Component.onDestruction: {
		batteryDpmsTimer.stop();
		Panels.lockDisplayOff = false;
		System.boostGpu("lock-in", false);
		System.boostGpu("lock-out", false);
	}

	Timer {
		id: resumeRefocusTimer
		onTriggered: {
			if (!root.lockActive)
				return;
			root.commitBump = root.commitBump === 0 ? 1 : 0;
			root.refocusRequested();
			root.resumeRefocusStep += 1;
			if (root.resumeRefocusStep < root.resumeRefocusDelays.length) {
				interval = root.resumeRefocusDelays[root.resumeRefocusStep];
				restart();
			}
		}
	}

	Timer {
		id: inputIdleTimer
		interval: 6000
		onTriggered: {
			if (root.activeDots === 0 && !root.checking && !root.unlocking && root.errorText === "")
				root.inputRevealed = false;
		}
	}

	Timer {
		id: errorClearTimer
		interval: 2400
		onTriggered: {
			if (root.activeDots === 0 && !root.checking) {
				root.errorText = "";
				root.errorPulse = false;
			}
		}
	}

	Timer {
		id: pruneDots
		interval: root.anim(0.55)
		onTriggered: {
			for (var i = dotModel.count - 1; i >= 0; i--) {
				if (dotModel.get(i).leaving)
					dotModel.remove(i);
			}
		}
	}

	SequentialAnimation {
		id: shakeAnim
		NumberAnimation { target: root; property: "shakeX"; to: -13; duration: root.anim(0.13); easing.type: Easing.OutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 12; duration: root.anim(0.20); easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: -8; duration: root.anim(0.18); easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 5; duration: root.anim(0.16); easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 0; duration: root.anim(0.14); easing.type: Easing.OutQuad }
	}

	// Pick installed PAM config once: quickshell (new installs) -> hyprlock (existing installs) -> login.
	Process {
		running: true
		command: ["sh", "-c", 'for c in quickshell hyprlock login; do [ -r "/etc/pam.d/$c" ] && { printf "%s" "$c"; exit 0; }; done; printf login']
		stdout: StdioCollector {
			onStreamFinished: {
				var cfg = this.text.trim();
				if (cfg !== "")
					root.pamConfig = cfg;
			}
		}
	}

	// Synchronous startup lock sentinels: lock on frame 0 if boot requested it or Quickshell restarted while locked.
	FileView {
		id: lockedSentinel
		path: root.runtimeDir + "/quickshell-locked"
		blockLoading: true
		printErrors: false
	}

	FileView {
		id: bootLockSentinel
		path: root.runtimeDir + "/quickshell-lock-on-start"
		blockLoading: true
		printErrors: false
	}

	CommandRunner {
		id: capsProc
		mode: "replace"
		command: ["sh", "-c", 'for f in /sys/class/leds/*::capslock/brightness; do [ -r "$f" ] && [ "$(cat "$f" 2>/dev/null)" = "1" ] && { printf 1; exit 0; }; done; printf 0']
		onFinished: (code, out) => {
			root.capsLock = out.trim() === "1";
		}
	}

	Timer {
		id: pamTimeout
		interval: 10000
		onTriggered: {
			if (!root.checking)
				return;
			root.timedOut = true;
			root.checking = false;
			root.pendingSecret = "";
			pam.abort();
			root.showError("Authentication timed out");
		}
	}

	PamContext {
		id: pam
		config: root.pamConfig

		onPamMessage: {
			if (pam.responseRequired) {
				if (root.pendingSecret !== "") {
					var secret = root.pendingSecret;
					root.pendingSecret = "";
					pam.respond(secret);
				} else {
					pam.abort();
				}
			} else if (pam.messageIsError && pam.message !== "") {
				root.errorText = pam.message;
			}
		}

		onCompleted: result => {
			pamTimeout.stop();
			root.checking = false;
			root.pendingSecret = "";
			if (root.timedOut) {
				root.timedOut = false;
				return;
			}
			if (result === PamResult.Success) {
				root.unlockSuccess();
			} else {
				root.showError(result === PamResult.MaxTries ? "Too many attempts" : (root.errorText || "Wrong password"));
			}
		}

		onError: {
			pamTimeout.stop();
			root.checking = false;
			root.pendingSecret = "";
			if (root.timedOut) {
				root.timedOut = false;
				return;
			}
			root.showError("Authentication error");
		}
	}

	// Superellipse gradient outline matching Hyprland's active border (odd-even ring, zero interior bleed).
	component GradientRing: Shape {
		id: ring

		property real borderWidth: 2
		property real radius: Theme.roundingShown
		property real power: Theme.ui.rounding.power ?? 2
		property color startColor: Theme.border
		property color endColor: Theme.border

		readonly property real rOuter: Math.max(0, Math.min(radius, width / 2, height / 2))
		readonly property real kOuter: rOuter * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)
		readonly property real bw: Math.max(0, Math.min(borderWidth, width / 2, height / 2))
		readonly property real rInner: Math.max(0, Math.min(radius - bw, (width - 2 * bw) / 2, (height - 2 * bw) / 2))
		readonly property real kInner: rInner * (1 - (8 * Math.pow(2, -1 / Math.max(1, power)) - 4) / 3)

		Behavior on startColor { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		Behavior on endColor { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

		preferredRendererType: Shape.CurveRenderer

		ShapePath {
			fillRule: ShapePath.OddEvenFill
			strokeColor: "transparent"
			strokeWidth: 0
			fillGradient: LinearGradient {
				x1: 0
				y1: 0
				x2: ring.width
				y2: ring.height
				GradientStop { position: 0.0; color: ring.startColor }
				GradientStop { position: 1.0; color: ring.endColor }
			}

			startX: ring.rOuter
			startY: 0
			PathLine { x: ring.width - ring.rOuter; y: 0 }
			PathCubic {
				x: ring.width; y: ring.rOuter
				control1X: ring.width - ring.kOuter; control1Y: 0
				control2X: ring.width; control2Y: ring.kOuter
			}
			PathLine { x: ring.width; y: ring.height - ring.rOuter }
			PathCubic {
				x: ring.width - ring.rOuter; y: ring.height
				control1X: ring.width; control1Y: ring.height - ring.kOuter
				control2X: ring.width - ring.kOuter; control2Y: ring.height
			}
			PathLine { x: ring.rOuter; y: ring.height }
			PathCubic {
				x: 0; y: ring.height - ring.rOuter
				control1X: ring.kOuter; control1Y: ring.height
				control2X: 0; control2Y: ring.height - ring.kOuter
			}
			PathLine { x: 0; y: ring.rOuter }
			PathCubic {
				x: ring.rOuter; y: 0
				control1X: 0; control1Y: ring.kOuter
				control2X: ring.kOuter; control2Y: 0
			}

			PathMove { x: ring.bw + ring.rInner; y: ring.bw }
			PathLine { x: ring.width - ring.bw - ring.rInner; y: ring.bw }
			PathCubic {
				x: ring.width - ring.bw; y: ring.bw + ring.rInner
				control1X: ring.width - ring.bw - ring.kInner; control1Y: ring.bw
				control2X: ring.width - ring.bw; control2Y: ring.bw + ring.kInner
			}
			PathLine { x: ring.width - ring.bw; y: ring.height - ring.bw - ring.rInner }
			PathCubic {
				x: ring.width - ring.bw - ring.rInner; y: ring.height - ring.bw
				control1X: ring.width - ring.bw; control1Y: ring.height - ring.bw - ring.kInner
				control2X: ring.width - ring.bw - ring.kInner; control2Y: ring.height - ring.bw
			}
			PathLine { x: ring.bw + ring.rInner; y: ring.height - ring.bw }
			PathCubic {
				x: ring.bw; y: ring.height - ring.bw - ring.rInner
				control1X: ring.bw + ring.kInner; control1Y: ring.height - ring.bw
				control2X: ring.bw; control2Y: ring.height - ring.bw - ring.kInner
			}
			PathLine { x: ring.bw; y: ring.bw + ring.rInner }
			PathCubic {
				x: ring.bw + ring.rInner; y: ring.bw
				control1X: ring.bw; control1Y: ring.bw + ring.kInner
				control2X: ring.bw + ring.kInner; control2Y: ring.bw
			}
		}
	}

	WlSessionLock {
		id: sessionLock
		locked: root.lockActive

		WlSessionLockSurface {
			id: surface
			color: "transparent"

			function ensureFocus(): void {
				if (root.lockActive)
					stage.forceActiveFocus();
			}

			onVisibleChanged: {
				if (visible) {
					ensureFocus();
					focusSettle.restart();
				}
			}

			FocusScope {
				id: stage
				anchors.fill: parent
				focus: true

				property real inputReveal: root.inputOpen ? 1 : 0
				property bool shaderFailed: false
				Behavior on inputReveal {
					NumberAnimation {
						duration: root.anim(0.60)
						easing.type: Easing.OutCubic
					}
				}

				readonly property color ringStart: root.unlocking ? Theme.accentGreen
					: root.errorText !== "" ? Theme.critical
					: root.checking ? Theme.accentGreen
					: root.capsLock ? Theme.warning
					: Theme.accentBlue
				readonly property color ringEnd: root.unlocking ? Theme.accentBlue
					: root.errorText !== "" ? Theme.critical
					: root.checking ? Theme.accentBlue
					: root.capsLock ? Theme.warning
					: Theme.accentPurple
				readonly property color glowColor: root.unlocking ? Theme.accentGreen
					: root.errorText !== "" ? Theme.critical
					: root.checking ? Theme.accentGreen
					: root.capsLock ? Theme.warning
					: Theme.accentBlue

				Component.onCompleted: {
					surface.ensureFocus();
					focusSettle.restart();
				}

				onActiveFocusChanged: {
					if (root.lockActive && !activeFocus)
						focusSettle.restart();
				}

				Connections {
					target: sessionLock
					function onSecureChanged() {
						if (sessionLock.secure) {
							surface.ensureFocus();
							focusSettle.restart();
						}
					}
				}

				Connections {
					target: stage.Window.window
					function onActiveChanged() {
						if (stage.Window.active)
							surface.ensureFocus();
					}
				}

				Connections {
					target: root
					function onRefocusRequested() {
						surface.ensureFocus();
						focusSettle.restart();
					}
				}

				Timer {
					id: focusSettle
					interval: 60
					onTriggered: surface.ensureFocus()
				}

				// Harmless 1 px commit trigger so resume refocus forces a Wayland surface commit.
				Rectangle {
					width: 1
					height: 1
					color: Theme.bgDeep
					opacity: root.commitBump === 0 ? 0.002 : 0.003
				}

				Keys.onPressed: event => {
					root.noteLockActivity();
					var key = event.key;
					if (key === Qt.Key_Return || key === Qt.Key_Enter) {
						if (!event.isAutoRepeat) {
							if (!root.inputOpen)
								root.revealInput();
							else if (root.password !== "")
								root.submit();
							else
								inputIdleTimer.restart();
						}
					} else if (key === Qt.Key_Space && !root.inputOpen && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
						if (!event.isAutoRepeat)
							root.revealInput();
					} else if (key === Qt.Key_Escape) {
						root.clearInput();
					} else if (key === Qt.Key_Backspace) {
						if (event.modifiers & Qt.ControlModifier)
							root.clearInput();
						else
							root.backspace();
					} else if (key === Qt.Key_U && (event.modifiers & Qt.ControlModifier)) {
						root.clearInput();
					} else if (key === Qt.Key_CapsLock) {
						capsDelay.restart();
					} else if (event.text && event.text.length > 0 && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
						if (event.isAutoRepeat && Date.now() - root.lockedAt < 400)
							return;
						var ch = event.text;
						if (ch.charCodeAt(0) >= 32 && ch.charCodeAt(0) !== 127)
							root.appendText(ch);
					} else {
						return;
					}
					event.accepted = true;
				}

				Timer {
					id: capsDelay
					interval: 40
					onTriggered: root.refreshCapsLock()
				}

				Component {
					id: saverComponent
					ScreensaverCanvas {
						onFailedChanged: stage.shaderFailed = failed
						Component.onCompleted: stage.shaderFailed = failed
						Component.onDestruction: stage.shaderFailed = false
					}
				}

				// Unified generative screensaver backdrop: stays phase-locked at 1:1 native pixels
				// across Screensaver -> LockScreen handoffs, falls back to Theme.bgMain when disabled
				// or on shader load failure, and zooms through cleanly on unlock.
				Item {
					anchors.fill: parent
					opacity: root.bgFade
					scale: root.unlocking ? (1.0 + (1 - root.bgFade) * 0.05) : 1.0

					Rectangle {
						anchors.fill: parent
						color: (!root.useScreensaver || stage.shaderFailed) ? Theme.bgMain : Theme.bgDeep
					}

					Loader {
						anchors.fill: parent
						active: root.useScreensaver && root.lockActive
						sourceComponent: saverComponent
					}

					Rectangle {
						anchors.fill: parent
						visible: root.useScreensaver && !stage.shaderFailed
						color: Theme.bgDeep
						opacity: 0.44 * stage.inputReveal
					}
				}

				MouseArea {
					property real lastX: -1
					property real lastY: -1

					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.BlankCursor
					onPressed: {
						root.noteLockActivity();
						surface.ensureFocus();
						if (!root.inputOpen)
							root.revealInput();
					}
					onPositionChanged: mouse => {
						if (lastX < 0) {
							lastX = mouse.x;
							lastY = mouse.y;
						} else if (Math.hypot(mouse.x - lastX, mouse.y - lastY) > 8) {
							lastX = mouse.x;
							lastY = mouse.y;
							root.noteLockActivity();
						}
						if (!stage.activeFocus)
							surface.ensureFocus();
					}
				}

				// Bottom-left monospace clock & date (shared with Screensaver.qml on the same pixel grid).
				CornerClock {
					id: cornerClock
					visible: (!root.useScreensaver || stage.shaderFailed) || Prefs.values.screensaverClock
					opacity: root.uiFade * (1.0 - 0.18 * stage.inputReveal)
					transform: Translate {
						y: Math.round((1 - root.uiFade) * (root.unlocking ? 18 : 24))
					}
				}

				// Quiet bottom-right Caps Lock notice at rest (hidden unless Caps Lock is on).
				StyledText {
					anchors.right: parent.right
					anchors.bottom: parent.bottom
					anchors.rightMargin: 60
					anchors.bottomMargin: 56
					visible: root.capsLock && !root.inputOpen
					text: "Caps Lock"
					font.family: Theme.fontMono
					font.pixelSize: Theme.fontSizeSmall
					color: Theme.warning
					opacity: root.uiFade * (1.0 - 0.5 * stage.inputReveal)
					layer.enabled: visible
					layer.effect: Halo {}
					transform: Translate {
						y: Math.round((1 - root.uiFade) * 16)
					}
				}

				// Freely expanding centered frosted Squircle blooming cleanly on typing:
				// dots stay at a fixed size & stride, positioned relative to the pill center
				// so width expansion and horizontal dot gliding never interfere.
				Item {
					id: fieldWrap
					anchors.centerIn: parent

					readonly property real dotSize: 16
					readonly property real dotStride: 23
					readonly property real padX: 28
					readonly property real minWidth: 180
					readonly property real maxWidth: Math.max(minWidth, surface.width - 96)
					readonly property real dotSpan: root.activeDots > 0
						? dotSize + (root.activeDots - 1) * dotStride
						: 0
					readonly property real targetWidth: Math.min(maxWidth, Math.max(minWidth, dotSpan + padX * 2))

					width: targetWidth
					height: 58
					visible: opacity > 0.005
					opacity: stage.inputReveal * root.uiFade
					scale: root.unlocking
						? (1.0 + (1 - root.uiFade) * 0.05)
						: (0.96 + 0.04 * stage.inputReveal)
					transform: Translate {
						x: root.shakeX
						y: Math.round((1 - stage.inputReveal) * 8)
					}

					Behavior on width {
						NumberAnimation {
							duration: root.anim(0.70)
							easing.type: Easing.OutCubic
						}
					}

					RectangularShadow {
						anchors.fill: parent
						radius: Theme.roundingShown
						offset.y: 12
						blur: 32
						color: Theme.alpha(Theme.shadow, 0.54)
					}

					RectangularShadow {
						anchors.fill: parent
						radius: Theme.roundingShown
						offset.y: 2
						blur: 24
						opacity: 0.34
						color: stage.glowColor

						Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
					}

					Squircle {
						anchors.fill: parent
						color: Theme.alpha(Theme.bgMain, 0.76)
						borderColor: Theme.alpha(Theme.textMain, 0.06)
						borderWidth: 1
					}

					GradientRing {
						anchors.fill: parent
						borderWidth: 2
						startColor: stage.ringStart
						endColor: stage.ringEnd
					}

					// Quiet breathing caret when summoned empty (Space/Enter/click or cleared by Backspace).
					Rectangle {
						id: readyCaret
						readonly property bool shown: root.inputRevealed && root.activeDots === 0 && !root.checking && !root.unlocking && root.errorText === ""
						anchors.centerIn: parent
						width: 2
						height: 22
						radius: 1
						color: root.capsLock ? Theme.warning : Theme.textDim
						visible: shown
						opacity: 0.78

						SequentialAnimation on opacity {
							running: readyCaret.shown && root.lockActive && !Panels.lockDisplayOff
							loops: Animation.Infinite
							NumberAnimation { to: 0.22; duration: 700; easing.type: Easing.InOutSine }
							NumberAnimation { to: 0.82; duration: 700; easing.type: Easing.InOutSine }
						}
					}

					// Center-anchored dot stage: fixed 16 px dots, 23 px stride, relaxed spring enter,
					// easeOutQuint glide, calm dim while checking, clean shrink on backspace/error.
					Item {
						id: dotField
						anchors.fill: parent
						anchors.leftMargin: 8
						anchors.rightMargin: 8
						clip: true
						opacity: root.checking ? 0.52 : 1.0

						Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

						readonly property real innerMax: Math.max(fieldWrap.dotSize, fieldWrap.maxWidth - fieldWrap.padX * 2)
						readonly property real overflowShift: Math.max(0, fieldWrap.dotSpan - innerMax)

						Item {
							id: dotCenter
							anchors.centerIn: parent

							Repeater {
								model: dotModel

								delegate: Item {
									id: dotItem

									required property int slot
									required property bool leaving

									property bool placed: false
									property real popScale: 0.55
									property real popOpacity: 0
									property real tintFlash: 1.0

									readonly property real targetX: -fieldWrap.dotSpan / 2 - dotField.overflowShift / 2 + slot * fieldWrap.dotStride
									readonly property color baseColor: root.unlocking ? Theme.accentGreen
										: root.errorPulse ? Theme.critical
										: Qt.tint(Theme.textStrong, Theme.alpha(slot % 2 === 0 ? Theme.accentBlue : Theme.accentPurple, tintFlash * 0.6))

									width: fieldWrap.dotSize
									height: fieldWrap.dotSize
									y: -height / 2
									opacity: popOpacity
									scale: popScale

									Component.onCompleted: {
										x = targetX;
										placed = true;
										enterAnim.start();
									}

									onTargetXChanged: {
										if (placed && !leaving)
											x = targetX;
									}

									onLeavingChanged: {
										if (leaving) {
											enterAnim.stop();
											leaveAnim.start();
										}
									}

									Behavior on x {
										enabled: dotItem.placed && !dotItem.leaving
										NumberAnimation {
											duration: root.anim(0.70)
											easing.type: Easing.OutCubic
										}
									}

									ParallelAnimation {
										id: enterAnim
										NumberAnimation { target: dotItem; property: "popOpacity"; to: 1; duration: root.anim(0.58); easing.type: Easing.OutCubic }
										NumberAnimation { target: dotItem; property: "popScale"; to: 1.0; duration: root.anim(0.58); easing.type: Easing.OutCubic }
										NumberAnimation { target: dotItem; property: "tintFlash"; to: 0; duration: root.anim(0.85); easing.type: Easing.OutCubic }
									}

									ParallelAnimation {
										id: leaveAnim
										NumberAnimation { target: dotItem; property: "popOpacity"; to: 0; duration: root.anim(0.42); easing.type: Easing.InCubic }
										NumberAnimation { target: dotItem; property: "popScale"; to: 0.55; duration: root.anim(0.42); easing.type: Easing.InCubic }
									}

									Rectangle {
										anchors.fill: parent
										radius: width / 2
										color: dotItem.baseColor

										Behavior on color { ColorAnimation { duration: root.anim(0.35) } }
									}
								}
							}
						}
					}
				}

				// Quiet status line beneath the center password pill for auth error or Caps Lock while typing.
				Item {
					id: statusBox
					anchors.horizontalCenter: parent.horizontalCenter
					y: Math.round(surface.height / 2 + 43)
					width: Math.min(480, surface.width - 96)
					height: 24
					opacity: root.uiFade

					readonly property string statusText: root.errorText !== "" ? root.errorText
						: (root.capsLock && root.inputOpen) ? "Caps Lock"
						: ""

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						y: statusBox.statusText !== "" ? 0 : 6
						opacity: statusBox.statusText !== "" ? 1 : 0
						text: statusBox.statusText
						font.family: Theme.fontMono
						font.pixelSize: Theme.fontSizeSmall
						color: root.errorText !== "" ? Theme.critical : Theme.warning
						layer.enabled: opacity > 0.01
						layer.effect: Halo {}

						Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
						Behavior on y { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
					}
				}
			}
		}
	}
}
