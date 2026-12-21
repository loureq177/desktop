import ".."
import "../widgets"
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Asymmetric monospace Wayland ext-session-lock-v1 lock screen:
// bottom-left monospace clock & date (paired with Screensaver.qml), quiet bottom-right
// lock indicator, choreographed lock/unlock depth transitions, and a fixed-width frosted
// Squircle blooming dead-center on typing with big 13 px spring-animated dots.
Scope {
	id: root

	property bool lockActive: false
	// Choreographed transition channels: backdrop pull-back/dissolve and staggered UI glide.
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
	property real fieldScale: 1.0
	property int activeDots: 0
	property int nextDotId: 1
	property double lockedAt: 0
	property string pamConfig: "hyprlock"
	readonly property bool inputOpen: activeDots > 0 || checking || unlocking || errorText !== ""
	readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))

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

	function triggerShake(): void {
		shakeAnim.restart();
	}

	function triggerTypePulse(): void {
		typePulse.restart();
	}

	function appendText(str: string): void {
		if (checking || unlocking || !lockActive || str === "")
			return;
		var room = 128 - password.length;
		if (room <= 0)
			return;
		var chunk = str.slice(0, room);
		errorClearTimer.stop();
		errorText = "";
		errorPulse = false;
		password += chunk;
		for (var i = 0; i < chunk.length; i++) {
			dotModel.append({ uid: nextDotId++, slot: activeDots, leaving: false });
			activeDots += 1;
		}
		triggerTypePulse();
	}

	function backspace(): void {
		if (checking || unlocking || !lockActive || password.length === 0)
			return;
		password = password.slice(0, -1);
		for (var i = dotModel.count - 1; i >= 0; i--) {
			if (!dotModel.get(i).leaving) {
				dotModel.setProperty(i, "leaving", true);
				activeDots = Math.max(0, activeDots - 1);
				pruneDots.restart();
				break;
			}
		}
	}

	function clearInput(): void {
		if (checking || unlocking || !lockActive)
			return;
		errorClearTimer.stop();
		password = "";
		errorText = "";
		errorPulse = false;
		clearDots();
	}

	function showError(msg: string): void {
		errorText = msg;
		errorPulse = true;
		clearDots();
		triggerShake();
		errorClearTimer.restart();
	}

	function submit(): void {
		if (checking || unlocking || !lockActive || password === "")
			return;
		errorClearTimer.stop();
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
		pamTimeout.stop();
		errorClearTimer.stop();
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

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				unlockOutAnim.stop();
				lockInAnim.stop();
				pamTimeout.stop();
				errorClearTimer.stop();
				root.password = "";
				root.pendingSecret = "";
				root.checking = false;
				root.unlocking = false;
				root.errorText = "";
				root.errorPulse = false;
				root.shakeX = 0;
				root.fieldScale = 1.0;
				root.bgFade = 0;
				root.uiFade = 0;
				root.lockedAt = Date.now();
				root.resetDotsNow();
				root.lockActive = true;
				root.refreshCapsLock();
				Quickshell.execDetached(["sh", "-c", ': > "$1"', "sh", root.runtimeDir + "/quickshell-locked"]);
				lockInAnim.restart();
			} else if (root.lockActive && !unlockOutAnim.running) {
				root.unlockSuccess();
			}
		}
	}

	// Choreographed lock-in: frosted backdrop blooms & settles back, followed 55 ms later by corner HUD.
	ParallelAnimation {
		id: lockInAnim
		onRunningChanged: System.boostGpu("lock-in", running)
		NumberAnimation {
			target: root
			property: "bgFade"
			to: 1
			duration: 420
			easing.type: Easing.BezierSpline
			easing.bezierCurve: Theme.easeOutQuint
		}
		SequentialAnimation {
			PauseAnimation { duration: 55 }
			NumberAnimation {
				target: root
				property: "uiFade"
				to: 1
				duration: 380
				easing.type: Easing.BezierSpline
				easing.bezierCurve: Theme.easeOutQuint
			}
		}
	}

	// Choreographed unlock: HUD & pill dissolve first, then frosted glass zooms gently into desktop.
	ParallelAnimation {
		id: unlockOutAnim
		onRunningChanged: System.boostGpu("lock-out", running)
		NumberAnimation {
			target: root
			property: "uiFade"
			to: 0
			duration: 160
			easing.type: Easing.OutCubic
		}
		SequentialAnimation {
			PauseAnimation { duration: 40 }
			NumberAnimation {
				target: root
				property: "bgFade"
				to: 0
				duration: 240
				easing.type: Easing.BezierSpline
				easing.bezierCurve: Theme.easeOutQuint
			}
		}
		onFinished: {
			if (root.bgFade <= 0.001) {
				root.lockActive = false;
				root.unlocking = false;
				root.resetDotsNow();
				Panels.locked = false;
			}
		}
	}
	Component.onDestruction: {
		System.boostGpu("lock-in", false);
		System.boostGpu("lock-out", false);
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
		interval: 220
		onTriggered: {
			for (var i = dotModel.count - 1; i >= 0; i--) {
				if (dotModel.get(i).leaving)
					dotModel.remove(i);
			}
		}
	}

	SequentialAnimation {
		id: typePulse
		NumberAnimation { target: root; property: "fieldScale"; to: 1.015; duration: 50; easing.type: Easing.OutCubic }
		NumberAnimation { target: root; property: "fieldScale"; to: 1.0; duration: 140; easing.type: Easing.OutCubic }
	}

	SequentialAnimation {
		id: shakeAnim
		NumberAnimation { target: root; property: "shakeX"; to: -13; duration: 40; easing.type: Easing.OutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 12; duration: 64; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: -8; duration: 56; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 5; duration: 48; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 0; duration: 44; easing.type: Easing.OutQuad }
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

	// Lock immediately on startup if boot requested it or if Quickshell restarted while locked.
	Process {
		running: true
		command: ["sh", "-c", 'd="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"; if [ -e "$d/quickshell-locked" ] || [ -e "$d/quickshell-lock-on-start" ]; then rm -f "$d/quickshell-lock-on-start"; printf lock; fi']
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text.trim() === "lock")
					Panels.lockScreen();
			}
		}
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
			pam.abort();
			root.checking = false;
			root.pendingSecret = "";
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

			Item {
				id: stage
				anchors.fill: parent
				focus: true

				property real inputReveal: root.inputOpen ? 1 : 0
				Behavior on inputReveal {
					NumberAnimation {
						duration: Theme.animFast
						easing.type: Easing.BezierSpline
						easing.bezierCurve: Theme.easeOutQuint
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

				Component.onCompleted: forceActiveFocus()

				Keys.onPressed: event => {
					var key = event.key;
					if (key === Qt.Key_Return || key === Qt.Key_Enter) {
						event.isAutoRepeat || root.submit();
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

				// Frosted backdrop: pulls back (1.06 -> 1.0) on lock-in, zooms through (1.0 -> 1.05) on unlock.
				Item {
					anchors.fill: parent
					opacity: root.bgFade
					scale: root.unlocking
						? (1.0 + (1 - root.bgFade) * 0.05)
						: (1.0 + (1 - root.bgFade) * 0.06 + 0.015 * stage.inputReveal)

					Rectangle {
						anchors.fill: parent
						color: Theme.bgDeep
					}

					Image {
						id: bgSource
						anchors.fill: parent
						source: Theme.wallpaperUrl
						fillMode: Image.PreserveAspectCrop
						sourceSize: Theme.wallpaperDecodeSize(surface.screen)
						asynchronous: false
						cache: true
						visible: false
						layer.enabled: status === Image.Ready
						layer.smooth: true
						layer.textureSize: Qt.size(Math.max(1, Math.round(width / 2)), Math.max(1, Math.round(height / 2)))
					}

					MultiEffect {
						id: blurPass1
						anchors.fill: parent
						source: bgSource
						visible: false
						autoPaddingEnabled: false
						blurEnabled: true
						blur: 0.85
						blurMax: 64
						blurMultiplier: 1.0
						layer.enabled: bgSource.status === Image.Ready
						layer.smooth: true
						layer.textureSize: Qt.size(Math.max(1, Math.round(width / 3)), Math.max(1, Math.round(height / 3)))
					}

					MultiEffect {
						anchors.fill: parent
						source: blurPass1
						visible: bgSource.status === Image.Ready
						opacity: Math.max(0.32, Math.min(1.0, (Theme.ui?.lock?.brightness ?? 0.55) * 1.38))
						autoPaddingEnabled: false
						blurEnabled: true
						blur: 0.70
						blurMax: 48
						blurMultiplier: 1.0
						saturation: Theme.ui?.lock?.vibrancy ?? 0.2
					}

					Rectangle {
						anchors.fill: parent
						gradient: Gradient {
							GradientStop { position: 0.0; color: Theme.alpha(Theme.bgDeep, 0.24 + 0.14 * stage.inputReveal) }
							GradientStop { position: 0.45; color: Theme.alpha(Theme.bgDeep, 0.04 + 0.16 * stage.inputReveal) }
							GradientStop { position: 1.0; color: Theme.alpha(Theme.bgDeep, 0.46 + 0.12 * stage.inputReveal) }
						}
					}
				}

				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.BlankCursor
					onPressed: stage.forceActiveFocus()
				}

				// Bottom-left monospace clock & date (paired with Screensaver.qml's corner-pinned HUD).
				Column {
					id: cornerClock
					anchors.left: parent.left
					anchors.bottom: parent.bottom
					anchors.leftMargin: 60
					anchors.bottomMargin: 46
					spacing: 2
					opacity: root.uiFade * (1.0 - 0.18 * stage.inputReveal)
					transform: Translate {
						y: Math.round((1 - root.uiFade) * (root.unlocking ? 18 : 24))
					}

					StyledText {
						text: Panels.now.toLocaleDateString(Qt.locale(), "dddd, d MMMM")
						font.family: Theme.fontMono
						font.pixelSize: Theme.fontSize
						color: Theme.alpha(Theme.textMain, 0.82)
						layer.enabled: true
						layer.effect: Halo {}
					}

					StyledText {
						text: Qt.formatTime(Panels.now, "HH:mm")
						font.family: Theme.fontMono
						font.pixelSize: 88
						font.bold: true
						tabular: true
						color: Theme.textStrong
						layer.enabled: true
						layer.effect: Halo {}
					}
				}

				// Bottom-right quiet lock emblem (and Caps Lock notice at rest).
				Row {
					anchors.right: parent.right
					anchors.bottom: parent.bottom
					anchors.rightMargin: 60
					anchors.bottomMargin: 56
					spacing: 10
					opacity: root.uiFade * (1.0 - 0.5 * stage.inputReveal)
					transform: Translate {
						y: Math.round((1 - root.uiFade) * 16)
					}

					StyledText {
						anchors.verticalCenter: parent.verticalCenter
						visible: root.capsLock && !root.inputOpen
						text: "Caps Lock"
						font.family: Theme.fontMono
						font.pixelSize: Theme.fontSizeSmall
						color: Theme.warning
						layer.enabled: visible
						layer.effect: Halo {}
					}

					Item {
						width: 40
						height: 40

						Squircle {
							anchors.fill: parent
							radius: 20
							color: Theme.alpha(Theme.bgMain, 0.52)
							borderColor: root.capsLock ? Theme.tintBorder(Theme.warning) : Theme.alpha(Theme.textMain, 0.14)
							borderWidth: 1
						}

						LineIcon {
							anchors.centerIn: parent
							name: "lock"
							size: 17
							color: root.capsLock ? Theme.warning : Theme.textStrong
							opacity: 0.85
						}
					}
				}

				// Fixed-width centered frosted Squircle blooming cleanly on typing:
				// constant inner width guarantees 100% glitch-free horizontal dot gliding.
				Item {
					id: fieldWrap
					anchors.centerIn: parent
					width: 336
					height: 56
					visible: opacity > 0.005
					opacity: stage.inputReveal * root.uiFade
					scale: (root.unlocking
						? (1.0 + (1 - root.uiFade) * 0.06)
						: (0.93 + 0.07 * stage.inputReveal)) * root.fieldScale
					transform: Translate {
						x: root.shakeX
						y: Math.round((1 - stage.inputReveal) * 14)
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

					// Constant-width dot stage: big 13 px dots, smooth spring enter, glide on easeOutQuint,
					// calm dim while checking (no wave), clean shrink on backspace/error.
					Item {
						id: dotField
						anchors.fill: parent
						anchors.leftMargin: 24
						anchors.rightMargin: 24
						clip: true
						opacity: root.checking ? 0.52 : 1.0

						Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

						readonly property real dotSize: root.activeDots > 18 ? 9.5 : root.activeDots > 12 ? 11 : 13
						readonly property real stride: root.activeDots <= 1 ? 0
							: Math.min(24, (width - dotSize) / Math.max(1, root.activeDots - 1))
						readonly property real span: root.activeDots > 0
							? dotSize + (root.activeDots - 1) * stride
							: 0

						Repeater {
							model: dotModel

							delegate: Item {
								id: dotItem

								required property int slot
								required property bool leaving

								property bool placed: false
								property real popScale: 0.2
								property real popOpacity: 0
								property real tintFlash: 1.0

								readonly property real targetX: (dotField.width - dotField.span) / 2 + slot * dotField.stride
								readonly property color baseColor: root.unlocking ? Theme.accentGreen
									: root.errorPulse ? Theme.critical
									: Qt.tint(Theme.textStrong, Theme.alpha(slot % 2 === 0 ? Theme.accentBlue : Theme.accentPurple, tintFlash * 0.6))

								width: dotField.dotSize
								height: dotField.dotSize
								y: (dotField.height - height) / 2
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
										duration: Theme.animFast
										easing.type: Easing.BezierSpline
										easing.bezierCurve: Theme.easeOutQuint
									}
								}

								ParallelAnimation {
									id: enterAnim
									NumberAnimation { target: dotItem; property: "popOpacity"; to: 1; duration: 110; easing.type: Easing.OutCubic }
									NumberAnimation { target: dotItem; property: "tintFlash"; to: 0; duration: 240; easing.type: Easing.OutCubic }
									SequentialAnimation {
										NumberAnimation { target: dotItem; property: "popScale"; to: 1.18; duration: 95; easing.type: Easing.OutCubic }
										NumberAnimation { target: dotItem; property: "popScale"; to: 1.0; duration: 120; easing.type: Easing.OutQuad }
									}
								}

								ParallelAnimation {
									id: leaveAnim
									NumberAnimation { target: dotItem; property: "popOpacity"; to: 0; duration: 120; easing.type: Easing.InCubic }
									NumberAnimation { target: dotItem; property: "popScale"; to: 0.2; duration: 120; easing.type: Easing.InCubic }
								}

								Rectangle {
									anchors.fill: parent
									radius: width / 2
									color: dotItem.baseColor

									Behavior on color { ColorAnimation { duration: 100 } }
								}
							}
						}
					}
				}

				// Quiet status line beneath the center password pill for auth error or Caps Lock while typing.
				Item {
					id: statusBox
					anchors.horizontalCenter: parent.horizontalCenter
					y: Math.round(surface.height / 2 + 42)
					width: 336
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
						Behavior on y { NumberAnimation { duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint } }
					}
				}
			}
		}
	}
}
