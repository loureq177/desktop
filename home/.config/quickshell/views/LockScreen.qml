import ".."
import "../widgets"
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes

// Reveal-on-type Wayland ext-session-lock-v1 lock screen:
// serene clock & date over creamy multi-pass blurred wallpaper at rest;
// the first keystroke shifts the clock upward, deepens the backdrop, and blooms
// an adaptive-width frosted Squircle dot pill with spring-animated typing dots.
Scope {
	id: root

	property bool lockActive: false
	property real fade: 0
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
		fadeAnim.stop();
		fadeAnim.duration = Theme.animFast;
		fadeAnim.easing.type = Easing.BezierSpline;
		fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
		fadeAnim.to = 0;
		fadeAnim.start();
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				fadeAnim.stop();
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
				root.lockedAt = Date.now();
				root.resetDotsNow();
				root.lockActive = true;
				root.refreshCapsLock();
				Quickshell.execDetached(["sh", "-c", ': > "$1"', "sh", root.runtimeDir + "/quickshell-locked"]);
				fadeAnim.duration = Theme.animNormal;
				fadeAnim.easing.type = Easing.BezierSpline;
				fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
				fadeAnim.to = 1;
				fadeAnim.start();
			} else if (root.lockActive && !fadeAnim.running) {
				root.unlockSuccess();
			}
		}
	}

	// Return smoothly to the clean clock canvas if an auth error goes unretried.
	Timer {
		id: errorClearTimer
		interval: 2600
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

	NumberAnimation {
		id: fadeAnim
		target: root
		property: "fade"
		onRunningChanged: System.boostGpu("lock", running)
		onFinished: {
			if (root.fade <= 0.001) {
				root.lockActive = false;
				root.unlocking = false;
				root.resetDotsNow();
				Panels.locked = false;
			}
		}
	}
	Component.onDestruction: System.boostGpu("lock", false)

	SequentialAnimation {
		id: typePulse
		NumberAnimation { target: root; property: "fieldScale"; to: 1.018; duration: 55; easing.type: Easing.OutCubic }
		NumberAnimation { target: root; property: "fieldScale"; to: 1.0; duration: 150; easing.type: Easing.OutCubic }
	}

	SequentialAnimation {
		id: shakeAnim
		NumberAnimation { target: root; property: "shakeX"; to: -14; duration: 40; easing.type: Easing.OutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 13; duration: 65; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: -9; duration: 58; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 5; duration: 50; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 0; duration: 46; easing.type: Easing.OutQuad }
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

			property real wavePhase: 0

			NumberAnimation on wavePhase {
				running: root.checking
				from: 0
				to: Math.PI * 2
				duration: 900
				loops: Animation.Infinite
			}

			Item {
				id: stage
				anchors.fill: parent
				opacity: root.fade
				focus: true

				// 0 at serene clock-only rest, 1 once typing/auth blooms the frosted dot pill.
				property real inputReveal: root.inputOpen ? 1 : 0
				Behavior on inputReveal {
					NumberAnimation {
						duration: Theme.animNormal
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

				// Solid opaque base so unlocked frames never bleed through.
				Rectangle {
					anchors.fill: parent
					color: Theme.bgDeep
				}

				// Multi-pass GPU blurred wallpaper; subtly zooms and deepens when typing blooms.
				Item {
					anchors.fill: parent
					scale: 1.0 + 0.025 * stage.inputReveal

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
						opacity: Math.max(0.3, Math.min(1.0, (Theme.ui?.lock?.brightness ?? 0.55) * 1.35))
						autoPaddingEnabled: false
						blurEnabled: true
						blur: 0.72
						blurMax: 48
						blurMultiplier: 1.0
						saturation: Theme.ui?.lock?.vibrancy ?? 0.2
					}
				}

				// Soft atmospheric edge vignette; deepens slightly when input opens to pull focus in.
				Rectangle {
					anchors.fill: parent
					gradient: Gradient {
						GradientStop { position: 0.0; color: Theme.alpha(Theme.bgDeep, 0.30 + 0.14 * stage.inputReveal) }
						GradientStop { position: 0.38; color: Theme.alpha(Theme.bgDeep, 0.04 + 0.16 * stage.inputReveal) }
						GradientStop { position: 0.62; color: Theme.alpha(Theme.bgDeep, 0.04 + 0.16 * stage.inputReveal) }
						GradientStop { position: 1.0; color: Theme.alpha(Theme.bgDeep, 0.36 + 0.16 * stage.inputReveal) }
					}
				}

				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.BlankCursor
					onPressed: stage.forceActiveFocus()
				}

				// Serene monumental clock & tracked date; sits dead center at rest and glides up on typing.
				Column {
					id: clockBlock
					anchors.centerIn: parent
					anchors.verticalCenterOffset: Math.round(-62 * stage.inputReveal + (1 - root.fade) * (root.unlocking ? -18 : 16))
					spacing: 8
					scale: (1.0 - 0.14 * stage.inputReveal) * (root.unlocking ? (1.0 + (1 - root.fade) * 0.04) : (0.96 + 0.04 * root.fade))
					opacity: 1.0 - 0.14 * stage.inputReveal

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Panels.now.toLocaleDateString(Qt.locale(), "dddd · d MMMM").toUpperCase()
						font.family: Theme.fontFamily
						font.pixelSize: Theme.fontSizeSmall
						font.weight: Font.DemiBold
						font.letterSpacing: 3.2
						color: Theme.alpha(Theme.textMain, 0.76)
						layer.enabled: true
						layer.effect: Halo {}
					}

					Row {
						anchors.horizontalCenter: parent.horizontalCenter
						spacing: 2
						layer.enabled: true
						layer.effect: Halo {}

						StyledText {
							text: Qt.formatTime(Panels.now, "HH")
							font.family: Theme.fontMono
							font.pixelSize: 124
							font.weight: Font.Bold
							font.letterSpacing: -4
							tabular: true
							color: Theme.textStrong
						}

						StyledText {
							text: ":"
							font.family: Theme.fontMono
							font.pixelSize: 112
							font.weight: Font.Normal
							color: Theme.alpha(Theme.textMain, 0.45)
							anchors.verticalCenter: parent.verticalCenter
							anchors.verticalCenterOffset: -6
						}

						StyledText {
							text: Qt.formatTime(Panels.now, "mm")
							font.family: Theme.fontMono
							font.pixelSize: 124
							font.weight: Font.Bold
							font.letterSpacing: -4
							tabular: true
							color: Theme.textStrong
						}
					}
				}

				// Reveal-on-type frosted Squircle pill: hidden at rest, blooms smoothly on first keystroke
				// and grows organically with passphrase length.
				Item {
					id: pillBloom
					anchors.horizontalCenter: parent.horizontalCenter
					y: Math.round(surface.height / 2 + 46 + (1 - stage.inputReveal) * 20)
					width: fieldWrap.width
					height: fieldWrap.height
					visible: stage.inputReveal > 0.005
					opacity: stage.inputReveal
					scale: (0.84 + 0.16 * stage.inputReveal) * root.fieldScale * (root.unlocking ? (1.0 + (1 - root.fade) * 0.04) : 1.0)
					transform: Translate { x: root.shakeX }

					Item {
						id: fieldWrap
						width: Math.max(168, Math.min(360, root.activeDots * 21 + 60))
						height: 52

						Behavior on width {
							NumberAnimation {
								duration: Theme.animFast
								easing.type: Easing.BezierSpline
								easing.bezierCurve: Theme.easeOutQuint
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
							opacity: 0.36
							color: stage.glowColor

							Behavior on color { ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
						}

						Squircle {
							anchors.fill: parent
							color: Theme.alpha(Theme.bgMain, 0.72)
							borderColor: Theme.alpha(Theme.textMain, 0.06)
							borderWidth: 1
						}

						GradientRing {
							anchors.fill: parent
							borderWidth: 2
							startColor: stage.ringStart
							endColor: stage.ringEnd
						}

						// Individually animated typing dots: spring pop, accent shimmer, easeOutQuint glide,
						// in-place backspace exit, and staggered wave during PAM verification.
						Item {
							id: dotField
							anchors.fill: parent
							anchors.leftMargin: 22
							anchors.rightMargin: 22
							clip: true

							readonly property real dotSize: root.activeDots > 18 ? 7.5 : root.activeDots > 13 ? 8.5 : 9.5
							readonly property real stride: root.activeDots <= 1 ? 0
								: Math.min(19, (width - dotSize) / Math.max(1, root.activeDots - 1))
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
									property real popScale: 0.16
									property real popOpacity: 0
									property real popY: 5
									property real tintFlash: 1.0

									readonly property real targetX: (dotField.width - dotField.span) / 2 + slot * dotField.stride
									readonly property real wave: root.checking && !leaving
										? 0.5 + 0.5 * Math.sin(surface.wavePhase - slot * 0.65)
										: 0
									readonly property color baseColor: root.unlocking ? Theme.accentGreen
										: root.errorPulse ? Theme.critical
										: root.checking ? Qt.tint(Theme.textStrong, Theme.alpha(Theme.accentGreen, 0.25 + 0.55 * wave))
										: Qt.tint(Theme.textStrong, Theme.alpha(slot % 2 === 0 ? Theme.accentBlue : Theme.accentPurple, tintFlash * 0.68))

									width: dotField.dotSize
									height: dotField.dotSize
									y: (dotField.height - height) / 2 + popY - wave * 3.5
									opacity: popOpacity
									scale: popScale + wave * 0.16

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

									Behavior on width {
										NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
									}
									Behavior on height {
										NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
									}

									ParallelAnimation {
										id: enterAnim
										NumberAnimation { target: dotItem; property: "popOpacity"; to: 1; duration: 130; easing.type: Easing.OutCubic }
										NumberAnimation { target: dotItem; property: "popY"; to: 0; duration: 180; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
										NumberAnimation { target: dotItem; property: "tintFlash"; to: 0; duration: 280; easing.type: Easing.OutCubic }
										SequentialAnimation {
											NumberAnimation { target: dotItem; property: "popScale"; to: 1.24; duration: 105; easing.type: Easing.OutCubic }
											NumberAnimation { target: dotItem; property: "popScale"; to: 1.0; duration: 135; easing.type: Easing.OutQuad }
										}
									}

									ParallelAnimation {
										id: leaveAnim
										NumberAnimation { target: dotItem; property: "popOpacity"; to: 0; duration: 130; easing.type: Easing.InCubic }
										NumberAnimation { target: dotItem; property: "popScale"; to: 0.16; duration: 130; easing.type: Easing.InCubic }
										NumberAnimation { target: dotItem; property: "popY"; to: -3; duration: 130; easing.type: Easing.InCubic }
									}

									Rectangle {
										anchors.fill: parent
										radius: width / 2
										color: dotItem.baseColor

										Behavior on color { ColorAnimation { duration: 110 } }
									}
								}
							}
						}
					}
				}

				// Quiet status whisper: only shown for auth errors or Caps Lock (works both idle and while typing).
				Item {
					id: statusBox
					anchors.horizontalCenter: parent.horizontalCenter
					y: Math.round(surface.height / 2 + (stage.inputReveal > 0.1 ? 112 : 96))
					width: 360
					height: 26

					readonly property string statusText: root.errorText !== "" ? root.errorText
						: root.capsLock ? "CAPS LOCK"
						: ""

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						y: statusBox.statusText !== "" ? 0 : 8
						opacity: statusBox.statusText !== "" ? 1 : 0
						text: statusBox.statusText
						font.family: Theme.fontFamily
						font.pixelSize: Theme.fontSizeTiny
						font.weight: Font.DemiBold
						font.letterSpacing: root.errorText !== "" ? 0.4 : 2.2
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
