import ".."
import "../widgets"
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pam
import Quickshell.Wayland
import QtQuick
import QtQuick.Effects

// Instant Wayland ext-session-lock-v1 screen powered by Quickshell + PAM.
// Locks in a single frame (<16 ms) with GPU-blurred wallpaper, shared multi-monitor
// input state, and runtime-marker recovery across boot/restarts.
Scope {
	id: root

	property bool lockActive: false
	property real fade: 0
	property string password: ""
	property string pendingSecret: ""
	property bool checking: false
	property string errorText: ""
	property bool capsLock: false
	property real shakeX: 0
	property string pamConfig: "hyprlock"
	readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || ("/run/user/" + Quickshell.env("UID"))

	function refreshCapsLock(): void {
		capsProc.run();
	}

	function triggerShake(): void {
		shakeAnim.restart();
	}

	function appendText(str: string): void {
		if (checking || !lockActive || str === "")
			return;
		if (password.length + str.length > 128)
			return;
		errorText = "";
		password += str;
	}

	function backspace(): void {
		if (checking || !lockActive || password.length === 0)
			return;
		password = password.slice(0, -1);
	}

	function clearInput(): void {
		if (checking || !lockActive)
			return;
		password = "";
		errorText = "";
	}

	function submit(): void {
		if (checking || !lockActive || password === "")
			return;
		checking = true;
		errorText = "";
		pendingSecret = password;
		password = "";
		pamTimeout.restart();
		if (!pam.start()) {
			pamTimeout.stop();
			checking = false;
			pendingSecret = "";
			errorText = "Authentication unavailable";
			triggerShake();
		}
	}

	function unlockSuccess(): void {
		pamTimeout.stop();
		checking = false;
		pendingSecret = "";
		password = "";
		errorText = "";
		Quickshell.execDetached(["rm", "-f", root.runtimeDir + "/quickshell-locked"]);
		fadeAnim.stop();
		fadeAnim.duration = 130;
		fadeAnim.easing.type = Easing.OutCubic;
		fadeAnim.to = 0;
		fadeAnim.start();
	}

	Connections {
		target: Panels
		function onLockedChanged() {
			if (Panels.locked) {
				fadeAnim.stop();
				pamTimeout.stop();
				root.password = "";
				root.pendingSecret = "";
				root.checking = false;
				root.errorText = "";
				root.shakeX = 0;
				root.lockActive = true;
				root.refreshCapsLock();
				Quickshell.execDetached(["sh", "-c", ': > "$1"', "sh", root.runtimeDir + "/quickshell-locked"]);
				fadeAnim.duration = 160;
				fadeAnim.easing.type = Easing.BezierSpline;
				fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
				fadeAnim.to = 1;
				fadeAnim.start();
			} else if (root.lockActive && !fadeAnim.running) {
				root.unlockSuccess();
			}
		}
	}

	NumberAnimation {
		id: fadeAnim
		target: root
		property: "fade"
		onFinished: {
			if (root.fade <= 0.001) {
				root.lockActive = false;
				Panels.locked = false;
			}
		}
	}

	SequentialAnimation {
		id: shakeAnim
		NumberAnimation { target: root; property: "shakeX"; to: -12; duration: 45; easing.type: Easing.OutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 12; duration: 75; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: -8; duration: 65; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 6; duration: 55; easing.type: Easing.InOutQuad }
		NumberAnimation { target: root; property: "shakeX"; to: 0; duration: 45; easing.type: Easing.OutQuad }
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
			root.errorText = "Authentication timed out";
			root.triggerShake();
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
				root.errorText = result === PamResult.MaxTries ? "Too many attempts" : (root.errorText || "Wrong password");
				root.triggerShake();
			}
		}

		onError: {
			pamTimeout.stop();
			root.checking = false;
			root.pendingSecret = "";
			root.errorText = "Authentication error";
			root.triggerShake();
		}
	}

	WlSessionLock {
		id: sessionLock
		locked: root.lockActive

		WlSessionLockSurface {
			id: surface
			color: "transparent"

			Item {
				anchors.fill: parent
				opacity: root.fade
				focus: true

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

				// Cached wallpaper blurred on GPU (0 ms CPU decode).
				Image {
					id: bgImg
					anchors.fill: parent
					source: Theme.wallpaperUrl
					fillMode: Image.PreserveAspectCrop
					sourceSize: Theme.wallpaperDecodeSize(surface.screen)
					asynchronous: false
					cache: true
					visible: false
				}

				MultiEffect {
					anchors.fill: parent
					source: bgImg
					visible: bgImg.status === Image.Ready
					blurEnabled: true
					blur: 0.65
					blurMax: 48
					blurMultiplier: 1.0
					brightness: Math.max(-0.8, Math.min(0, (Theme.ui?.lock?.brightness ?? 0.55) - 1.0))
					saturation: Theme.ui?.lock?.vibrancy ?? 0.2
				}

				// Subtle dark scrim for crisp legibility on any wallpaper.
				Rectangle {
					anchors.fill: parent
					color: Theme.alpha(Theme.bgDeep, 0.28)
				}

				MouseArea {
					anchors.fill: parent
					cursorShape: Qt.BlankCursor
				}

				// Center clock, date, and password pill.
				Column {
					anchors.centerIn: parent
					anchors.verticalCenterOffset: -20
					spacing: 12
					scale: 0.97 + 0.03 * root.fade

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Qt.formatTime(Panels.now, "HH:mm")
						font.family: Theme.fontMono
						font.pixelSize: 96
						font.bold: true
						tabular: true
						color: Theme.textStrong
						layer.enabled: true
						layer.effect: Halo {}
					}

					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						text: Panels.now.toLocaleDateString(Qt.locale(), "dddd d MMMM")
						font.family: Theme.fontMono
						font.pixelSize: 18
						color: Theme.textMain
						layer.enabled: true
						layer.effect: Halo {}
					}

					Item {
						width: 1
						height: 28
					}

					// Password pill matching Theme tokens & hyprlock state semantics.
					Rectangle {
						id: pill
						anchors.horizontalCenter: parent.horizontalCenter
						width: 384
						height: 54
						radius: Theme.roundingWindow
						color: Theme.alpha(Theme.bgMain, 0.76)
						border.width: 2
						border.color: root.errorText !== "" ? Theme.critical
							: root.checking ? Theme.accentGreen
							: root.capsLock ? Theme.warning
							: Theme.accentBlue
						transform: Translate { x: root.shakeX }

						Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

						Item {
							anchors.fill: parent
							anchors.leftMargin: 20
							anchors.rightMargin: 20
							clip: true

							Row {
								anchors.centerIn: parent
								spacing: 10
								opacity: root.checking ? 0.45 : 1

								Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

								Repeater {
									model: root.password.length

									delegate: Rectangle {
										width: 9
										height: 9
										radius: 5
										color: Theme.textStrong
									}
								}
							}
						}
					}

					// Quiet status line: only shown for error, checking, or Caps Lock.
					StyledText {
						anchors.horizontalCenter: parent.horizontalCenter
						height: 22
						text: root.errorText !== "" ? root.errorText
							: root.checking ? "Checking…"
							: root.capsLock ? "Caps Lock"
							: ""
						font.family: Theme.fontMono
						font.pixelSize: Theme.fontSizeSmall
						color: root.errorText !== "" ? Theme.critical
							: root.checking ? Theme.accentGreen
							: Theme.warning
						layer.enabled: text !== ""
						layer.effect: Halo {}
					}
				}
			}
		}
	}
}
