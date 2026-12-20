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
	readonly property string styleName: Prefs.values.screensaverStyle || "topo"
	property real fade: 0
	property real elapsed: 0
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
			fadeAnim.duration = 650;
			fadeAnim.easing.type = Easing.BezierSpline;
			fadeAnim.easing.bezierCurve = Theme.easeOutQuint;
			fadeAnim.to = 1;
			fadeAnim.start();
		} else {
			armTimer.stop();
			armed = false;
			fadeAnim.duration = 180;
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

	// Native compositor vsync clock (60–165 Hz) for buttery-smooth GPU shader motion.
	FrameAnimation {
		running: win.visible
		onTriggered: win.elapsed += Math.min(frameTime, 0.05)
	}

	Item {
		anchors.fill: parent
		opacity: win.fade
		focus: win.active

		Keys.onPressed: event => {
			win.dismiss();
			event.accepted = true;
		}

		ShaderEffect {
			anchors.fill: parent
			readonly property real uTime: win.elapsed
			readonly property real uMode: win.styleName === "cascade" ? 2.0 : win.styleName === "constellation" ? 1.0 : 0.0
			readonly property vector2d uResolution: Qt.vector2d(Math.max(1, width), Math.max(1, height))
			readonly property color uBg: Qt.rgba(Qt.color(Theme.bgDeep).r, Qt.color(Theme.bgDeep).g, Qt.color(Theme.bgDeep).b, 1)
			readonly property color uMuted: Qt.color(Theme.textMuted)
			readonly property color uBlue: Qt.color(Theme.accentBlue)
			readonly property color uPurple: Qt.color(Theme.accentPurple)
			readonly property color uTeal: Qt.color(Theme.activeColors?.teal ?? Theme.accentBlue)
			readonly property color uBright: Qt.color(Theme.textStrong)
			fragmentShader: Qt.resolvedUrl("../shaders/screensaver.frag.qsb")
		}

		// Minimal borderless clock fixed in the bottom-left corner.
		StyledText {
			id: hud
			visible: Prefs.values.screensaverClock
			anchors.left: parent.left
			anchors.bottom: parent.bottom
			anchors.leftMargin: 56
			anchors.bottomMargin: 44
			text: Qt.formatTime(Panels.now, "HH:mm")
			font.family: Theme.fontMono
			font.pixelSize: 96
			font.bold: true
			tabular: true
			color: Theme.alpha(Theme.textStrong, 0.90)
			style: Text.Outline
			styleColor: Theme.alpha(Theme.bgDeep, 0.72)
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
