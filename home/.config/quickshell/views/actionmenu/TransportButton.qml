import "../.."
import "../../widgets"
import QtQuick

// Media transport control button (previous, play/pause, next) with keyboard focus ring.
Rectangle {
	id: tBtn

	property string icon: ""
	property bool primary: false
	property bool active: false
	property bool interactive: true
	property bool focused: false
	signal triggered()

	implicitWidth: primary ? 46 : 40
	implicitHeight: primary ? 46 : 40
	radius: primary ? 23 : Theme.roundingElement
	opacity: interactive ? 1 : 0.35
	scale: focused ? 1.07 : 1.0
	color: primary
		? (active ? (tArea.containsMouse || focused ? Theme.hoverOn(Theme.accentBlue) : Theme.accentBlue)
			: (tArea.containsMouse || focused ? Theme.tintHover(Theme.accentBlue) : Theme.tint(Theme.accentBlue)))
		: (tArea.containsMouse || focused ? Theme.selectionBg : "transparent")
	border.color: focused ? (primary ? Theme.textStrong : Theme.accentBlue)
		: primary ? (active ? "transparent" : Theme.tintBorder(Theme.accentBlue))
		: (tArea.containsMouse ? Theme.tileBorderHover : "transparent")
	border.width: focused ? 2 : Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
	Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

	Press {
		id: tPress
		target: tBtn
		depth: 0.90
	}

	LineIcon {
		anchors.centerIn: parent
		anchors.horizontalCenterOffset: tBtn.icon === "play" ? 1 : 0
		name: tBtn.icon
		size: tBtn.primary ? 21 : 19
		color: tBtn.primary ? (tBtn.active ? Theme.bgMain : Theme.accentBlue) : (tBtn.focused ? Theme.textStrong : Theme.textMain)
	}

	MouseArea {
		id: tArea
		anchors.fill: parent
		enabled: tBtn.interactive
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onPressed: tPress.restart()
		onClicked: tBtn.triggered()
	}
}
