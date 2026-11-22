import ".."
import QtQuick

// A labelled button, outlined or filled (`primary`), with an optional `icon`;
// `danger` paints it red.
Rectangle {
	id: root

	property string text: ""
	property string icon: ""
	property bool primary: false
	property bool danger: false
	readonly property bool hovered: area.containsMouse

	signal clicked()

	// Of the label's own width, not the row's: the label narrows in a button
	// made narrower than it (a layout's fillWidth) and elides.
	implicitWidth: (icon !== "" ? 14 + row.spacing : 0) + label.implicitWidth + 20
	implicitHeight: Theme.controlHeight
	radius: Theme.roundingSubtle
	color: primary ? (hovered ? Theme.hoverOn(Theme.accentBlue) : Theme.accentBlue)
		: danger ? (hovered ? Theme.tintHover(Theme.critical) : Theme.tint(Theme.critical))
		: Theme.hairline === 0 ? (hovered ? Theme.raisedBg : Theme.hoverBg)
		: (hovered ? Theme.hoverBg : "transparent")
	border.color: danger ? Theme.tintBorder(Theme.critical) : (hovered ? Theme.tileBorderHover : Theme.tileBorder)
	border.width: primary ? 0 : Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }

	Press {
		id: press
		target: root
	}

	Lit {
		anchors.centerIn: parent
		lit: root.hovered
		rest: label.color

	Row {
		id: row
		spacing: 6

		LineIcon {
			anchors.verticalCenter: parent.verticalCenter
			name: root.icon
			size: 14
			color: label.color
		}

		StyledText {
			id: label
			anchors.verticalCenter: parent.verticalCenter
			width: Math.min(implicitWidth, root.width - root.implicitWidth + implicitWidth)
			elide: Text.ElideRight
			text: root.text
			font.pixelSize: Theme.fontSizeSmall
			font.bold: root.primary
			color: root.primary ? Theme.bgMain : root.danger ? Theme.critical : Theme.textDim
		}
	}
	}

	MouseArea {
		id: area
		anchors.fill: parent
		hoverEnabled: true
		cursorShape: Qt.PointingHandCursor
		onPressed: press.restart()
		onClicked: root.clicked()
	}
}
