import ".."
import QtQuick

// The one on/off switch: in a page's header and in the settings' rows.
Rectangle {
	id: root

	property bool on: false
	// Clickable on its own; in a row the row takes the click.
	property bool interactive: false
	property color tone: Theme.accentBlue
	signal toggled()

	implicitWidth: 36
	implicitHeight: 20
	radius: height / 2
	color: on ? tone : Theme.track
	border.color: on ? tone : Theme.tileBorderHover
	border.width: Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

	Rectangle {
		width: parent.height - 6
		height: width
		radius: width / 2
		x: root.on ? parent.width - width - 3 : 3
		anchors.verticalCenter: parent.verticalCenter
		color: root.on ? Theme.bgMain : Theme.textDim

		Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		Behavior on color { ColorAnimation { duration: Theme.animFast } }
	}

	MouseArea {
		anchors.fill: parent
		anchors.margins: -10
		enabled: root.interactive
		cursorShape: Qt.PointingHandCursor
		onClicked: root.toggled()
	}
}
