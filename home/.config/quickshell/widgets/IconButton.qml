import ".."
import QtQuick

// A square line-icon button, outlined or bare; `danger` turns it red under the pointer.
Rectangle {
	id: button

	property string icon: ""
	property int iconSize: 16
	property bool outlined: true
	property bool danger: false
	property int hitPadding: 0
	readonly property bool hovered: button.enabled && area.containsMouse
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

	LineIcon {
		anchors.centerIn: parent
		name: button.icon
		size: button.iconSize
		color: button.hovered ? (button.danger ? Theme.critical : Qt.colorEqual(button.iconColor, Theme.textDim) ? Theme.textMain : Theme.textStrong) : button.iconColor

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
	}

	MouseArea {
		id: area
		anchors.fill: parent
		anchors.margins: -button.hitPadding
		enabled: button.enabled
		hoverEnabled: true
		cursorShape: button.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
		onPressed: press.restart()
		onClicked: {
			button.wasClicked = true;
			button.clicked();
		}
	}
}
