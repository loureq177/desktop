import "../.."
import Quickshell.Widgets
import QtQuick
import QtQuick.Effects

// Monochrome tray/app icon that switches to full color when hovered or attention-demanding.
IconImage {
	property bool colored: false
	property color tint: Theme.textMain

	anchors.verticalCenter: parent.verticalCenter
	implicitSize: 16
	layer.enabled: !colored
	layer.effect: MultiEffect {
		saturation: -1.0
		colorization: 1.0
		colorizationColor: tint
	}
}
