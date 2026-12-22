import ".."
import QtQuick

// A labelled button, outlined, bare (`!outlined`), softly filled (`subtle`) or filled (`primary`),
// with an optional `icon`; `danger` paints it red, `key` shows its hotkey after the label.
Rectangle {
	id: root

	property string text: ""
	property string icon: ""
	property string key: ""
	property bool primary: false
	property bool subtle: false
	property bool danger: false
	property bool outlined: true
	property int hitPadding: 0
	readonly property bool hovered: root.enabled && area.containsMouse

	signal clicked()

	// Of the label's own width, not the row's: the label narrows in a button
	// made narrower than it (a layout's fillWidth) and elides.
	implicitWidth: (icon !== "" ? 14 + row.spacing : 0) + label.implicitWidth + (key !== "" ? hint.implicitWidth + row.spacing : 0) + 20
	implicitHeight: Theme.controlHeight
	radius: Theme.roundingSubtle
	color: primary ? (hovered ? Theme.hoverOn(Theme.accentBlue) : Theme.accentBlue)
		: danger ? (hovered ? Theme.tintHover(Theme.critical) : Theme.tint(Theme.critical))
		: subtle ? (hovered ? Theme.raisedBg : Theme.raised)
		: outlined && Theme.hairline === 0 ? (hovered ? Theme.raisedBg : Theme.hoverBg)
		: (hovered ? Theme.hoverBg : "transparent")
	border.color: !outlined || primary ? "transparent" : danger ? Theme.tintBorder(Theme.critical) : (hovered ? Theme.tileBorderHover : Theme.tileBorder)
	border.width: !outlined || primary ? 0 : Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }

	Press {
		id: press
		target: root
	}

	Row {
		id: row
		anchors.centerIn: parent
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
			color: root.primary ? Theme.bgMain : root.danger ? Theme.critical : root.hovered ? Theme.textMain : Theme.textDim

			Behavior on color { ColorAnimation { duration: Theme.animFast } }
		}

		HotkeyHint {
			id: hint
			// Apart from the label: a key, not a word of it.
			leftPadding: 4
			anchors.verticalCenter: parent.verticalCenter
			key: root.key
			lit: root.hovered
			color: root.primary ? Theme.bgMain : root.danger ? Theme.critical : root.hovered ? Theme.textMain : Theme.textDim
		}
	}

	MouseArea {
		id: area
		anchors.fill: parent
		anchors.margins: -root.hitPadding
		enabled: root.enabled
		hoverEnabled: true
		cursorShape: root.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
		onPressed: press.restart()
		onClicked: root.clicked()
	}
}
