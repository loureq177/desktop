import ".."
import QtQuick

// Shared GPU-accelerated generative screensaver surface (Topographic isolines,
// Orbital harmonics, Phosphor cascade). Driven by Panels.screensaverElapsed so
// multi-monitor surfaces and the screensaver->lockscreen handoff stay phase-locked.
ShaderEffect {
	id: canvas

	readonly property string styleName: Prefs.values.screensaverStyle || "topo"
	readonly property real uTime: Panels.screensaverElapsed
	readonly property real uMode: styleName === "cascade" ? 2.0 : styleName === "constellation" ? 1.0 : 0.0
	readonly property vector2d uResolution: Qt.vector2d(Math.max(1, width), Math.max(1, height))
	readonly property color uBg: Qt.rgba(Qt.color(Theme.bgDeep).r, Qt.color(Theme.bgDeep).g, Qt.color(Theme.bgDeep).b, 1)
	readonly property color uMuted: Qt.color(Theme.textMuted)
	readonly property color uBlue: Qt.color(Theme.accentBlue)
	readonly property color uPurple: Qt.color(Theme.accentPurple)
	readonly property color uTeal: Qt.color(Theme.activeColors?.teal ?? Theme.accentBlue)
	readonly property color uBright: Qt.color(Theme.textStrong)

	readonly property bool failed: status === ShaderEffect.Error

	visible: !failed
	fragmentShader: Qt.resolvedUrl("../shaders/screensaver.frag.qsb")
}
