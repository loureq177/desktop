import ".."
import "../widgets"
import Quickshell
import Quickshell.Wayland
import QtQuick

// Multi-monitor GPU-accelerated generative screensaver (Topographic isolines,
// Orbital harmonics, Phosphor cascade) with optional minimalist borderless clock.
PanelWindow {
	id: win

	required property var modelData
	readonly property bool active: Panels.screensaver
	property real fade: 0
	property bool armed: false
	property real originX: -1
	property real originY: -1

	screen: modelData
	visible: active || fade > 0
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0
	WlrLayershell.layer: WlrLayer.Overlay
	WlrLayershell.namespace: "quickshell"
	WlrLayershell.keyboardFocus: active && screen === Panels.screen ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

	anchors {
		top: true
		bottom: true
		left: true
		right: true
	}

	function isModifierKey(key: int): bool {
		return key === Qt.Key_Shift
			|| key === Qt.Key_Control
			|| key === Qt.Key_Alt
			|| key === Qt.Key_AltGr
			|| key === Qt.Key_Meta
			|| key === Qt.Key_Super_L
			|| key === Qt.Key_Super_R
			|| key === Qt.Key_Hyper_L
			|| key === Qt.Key_Hyper_R;
	}

	function dismiss(): void {
		if (Panels.screensaver)
			Panels.screensaver = false;
	}

	onActiveChanged: {
		fadeAnim.stop();
		if (active) {
			armed = false;
			originX = -1;
			originY = -1;
			armTimer.restart();
			fadeAnim.duration = Math.round(Theme.animNormal * 1.8);
			fadeAnim.easing.type = Easing.BezierSpline;
			fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
			fadeAnim.to = 1;
			fadeAnim.start();
		} else {
			armTimer.stop();
			armed = false;
			if (Panels.locked) {
				// LockScreen already owns the display via WlSessionLock; drop overlay immediately.
				fade = 0;
				return;
			}
			fadeAnim.duration = Theme.animFast;
			fadeAnim.easing.type = Easing.OutCubic;
			fadeAnim.to = 0;
			fadeAnim.start();
		}
	}

	Timer {
		id: armTimer
		interval: 450
		onTriggered: win.armed = true
	}

	NumberAnimation {
		id: fadeAnim
		target: win
		property: "fade"
	}

	Item {
		anchors.fill: parent
		opacity: win.fade
		focus: win.active

		Keys.onPressed: event => {
			// Ignore bare modifiers so chords like SUPER+Escape can lock seamlessly from screensaver.
			if (win.isModifierKey(event.key))
				return;
			win.dismiss();
			event.accepted = true;
		}

		Rectangle {
			anchors.fill: parent
			color: saverCanvas.failed ? Theme.bgMain : Theme.bgDeep
		}

		ScreensaverCanvas {
			id: saverCanvas
			anchors.fill: parent
		}

		// Minimal borderless date & clock shared with LockScreen.qml on the same pixel grid.
		CornerClock {
			visible: Prefs.values.screensaverClock
		}

		MouseArea {
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.BlankCursor
			onPressed: win.dismiss()
			onPositionChanged: mouse => {
				if (!win.armed)
					return;
				if (win.originX < 0) {
					win.originX = mouse.x;
					win.originY = mouse.y;
					return;
				}
				if (Math.hypot(mouse.x - win.originX, mouse.y - win.originY) > 24)
					win.dismiss();
			}
		}
	}
}
