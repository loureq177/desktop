import ".."
import QtQuick

// Bottom-left monospace date & clock shared by LockScreen and Screensaver so both sit on the exact same pixel grid.
Column {
	id: root

	anchors.left: parent.left
	anchors.bottom: parent.bottom
	anchors.leftMargin: 60
	anchors.bottomMargin: 46
	spacing: 2

	StyledText {
		text: Panels.now.toLocaleDateString(Qt.locale(), "dddd, d MMMM")
		font.family: Theme.fontMono
		font.pixelSize: Theme.fontSize
		color: Theme.alpha(Theme.textMain, 0.82)
		layer.enabled: root.visible
		layer.effect: Halo {}
	}

	StyledText {
		text: Qt.formatTime(Panels.now, "HH:mm")
		font.family: Theme.fontMono
		font.pixelSize: 88
		font.bold: true
		tabular: true
		color: Theme.textStrong
		layer.enabled: root.visible
		layer.effect: Halo {}
	}
}
