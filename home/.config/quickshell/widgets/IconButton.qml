import ".."
import QtQuick

// A square line-icon button, outlined or bare; `danger` turns it red under the pointer.
Rectangle {
	id: button

	property string icon: ""
	property int iconSize: 16
	property bool outlined: true
	property bool danger: false
	readonly property bool hovered: area.containsMouse
	// Clicked since the pointer came: its tip has said enough.
	property bool wasClicked: false
	onHoveredChanged: {
		if (!hovered)
			wasClicked = false;
	}
	property color iconColor: Theme.textDim

	signal clicked()

	implicitWidth: Theme.controlHeight
	implicitHeight: Theme.controlHeight
	radius: Theme.roundingSubtle
	// Without the windows' border an outlined one is filled instead.
	color: outlined && Theme.hairline === 0 ? (hovered ? Theme.raisedBg : Theme.hoverBg) : hovered ? Theme.hoverBg : "transparent"
	border.color: !outlined ? "transparent" : hovered ? Theme.tileBorderHover : Theme.tileBorder
	border.width: Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }

	Press {
		id: press
		target: button
	}

	Lit {
		anchors.centerIn: parent
		lit: button.hovered
		rest: button.iconColor
		towards: button.danger ? Theme.critical : Theme.textMain

		LineIcon {
			name: button.icon
			size: button.iconSize
			color: button.iconColor
		}
	}

	MouseArea {
		id: area
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onPressed: press.restart()
		onClicked: {
			button.wasClicked = true;
			button.clicked();
		}
	}
}
