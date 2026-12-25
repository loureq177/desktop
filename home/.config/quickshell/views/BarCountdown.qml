import ".."
import "../widgets"
import Quickshell
import QtQuick

// A countdown in the middle of the bar, calm out of the corner of an eye: whole minutes in
// dim colours, its own colour and the seconds only in the last minute.
Rectangle {
	id: root

	property bool wanted: false
	property int secondsLeft: 0
	property int total: 0
	property string icon: ""
	property color tone: Theme.accentBlue
	property string overrideText: ""
	property bool armed: false
	property bool barBottom: false
	readonly property bool hovered: area.containsMouse
	readonly property bool last: secondsLeft <= 60
	// Moves once a minute, as the text does.
	readonly property int shown: last ? secondsLeft : Math.ceil(secondsLeft / 60) * 60

	signal activated()
	signal rightClicked()

	function text(s: int): string {
		if (s <= 60)
			return Modes.timerText(s);
		var min = Math.ceil(s / 60), h = Math.floor(min / 60);
		return h > 0 ? h + " h" + (min % 60 ? " " + min % 60 + " min" : "") : min + " min";
	}

	anchors.centerIn: parent
	height: parent.height
	width: row.implicitWidth + 16
	radius: Theme.roundingElement
	color: armed ? Theme.tint(Theme.warning) : hovered ? Theme.raisedBg : "transparent"
	visible: opacity > 0
	opacity: wanted ? 1 : 0

	Behavior on opacity {
		NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
	}
	Behavior on color {
		ColorAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
	}

	Row {
		id: row
		readonly property real ratio: QsWindow.window?.devicePixelRatio ?? Screen.devicePixelRatio
		anchors.centerIn: parent
		height: parent.height
		spacing: 10
		layer.enabled: true
		layer.smooth: true
		layer.textureSize: width > 0 && height > 0
			? Qt.size(Math.ceil(width * ratio), Math.ceil(height * ratio))
			: Qt.size(0, 0)
		layer.effect: Halo {}

		LineIcon {
			anchors.verticalCenter: parent.verticalCenter
			name: root.icon
			color: root.armed ? Theme.warning : root.last ? root.tone : Theme.textDim
		}

		Level {
			anchors.verticalCenter: parent.verticalCenter
			visible: root.overrideText === ""
			height: 6
			radius: 3
			value: root.total > 0 ? root.shown / root.total : 0
			fill: root.last ? root.tone : Theme.textDim
		}

		// As wide as its longest text: the row stays put as it changes.
		StyledText {
			id: time
			anchors.verticalCenter: parent.verticalCenter
			width: root.overrideText !== "" ? overrideRoom.width : Math.max(startRoom.width, lastRoom.width)
			text: root.overrideText !== "" ? root.overrideText : root.text(root.secondsLeft)
			tabular: root.overrideText === ""
			font.bold: root.last || root.armed
			font.pixelSize: Theme.fontSizeBar
			color: root.armed ? Theme.warning : root.last ? Theme.textMain : Theme.textDim

			TextMetrics {
				id: overrideRoom
				font.family: Theme.fontFamily
				font.pixelSize: Theme.fontSizeBar
				font.bold: root.last || root.armed
				text: root.overrideText
			}

			TextMetrics {
				id: startRoom
				font.family: Theme.fontFamily
				font.pixelSize: Theme.fontSizeBar
				font.bold: true
				text: root.text(root.total)
			}

			TextMetrics {
				id: lastRoom
				font.family: Theme.fontFamily
				font.pixelSize: Theme.fontSizeBar
				font.bold: true
				text: "0:00"
			}
		}
	}

	MouseArea {
		id: area
		anchors {
			fill: parent
			topMargin: root.barBottom ? 0 : -Theme.barMarginY
			bottomMargin: root.barBottom ? -Theme.barMarginY : 0
		}
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		acceptedButtons: Qt.LeftButton | Qt.RightButton
		onClicked: mouse => {
			if (mouse.button === Qt.RightButton)
				root.rightClicked();
			else
				root.activated();
		}
	}
}
