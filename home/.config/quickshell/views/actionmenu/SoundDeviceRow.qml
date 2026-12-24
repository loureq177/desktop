import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

// Selectable audio output/input device row for SoundSubView.
Rectangle {
	id: dev

	required property var modelData
	property bool sink: false
	property bool selected: false
	readonly property bool current: (modelData?.value ?? -1) === (sink ? Audio.sink?.id : Audio.source?.id)

	signal hovered()
	signal activated()

	Layout.fillWidth: true
	Layout.preferredHeight: Theme.rowHeightDrawer
	radius: Theme.roundingElement
	color: current ? Theme.tint(Theme.accentBlue) : Theme.raised
	border.color: current ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
	border.width: Theme.hairline

	Behavior on color { ColorAnimation { duration: Theme.animFast } }
	Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

	ListHighlight { selected: dev.selected }
	HoverSelect { onSelected: dev.hovered() }

	MouseArea {
		anchors.fill: parent
		cursorShape: Qt.PointingHandCursor
		onClicked: dev.activated()
	}

	RowLayout {
		anchors.fill: parent
		anchors.leftMargin: 12
		anchors.rightMargin: 12
		spacing: 10

		LineIcon {
			name: dev.modelData?.icon || (dev.sink ? "speaker" : "mic")
			size: 16
			color: dev.current ? Theme.accentBlue : Theme.textDim
		}

		StyledText {
			Layout.fillWidth: true
			text: dev.modelData?.label ?? ""
			font.bold: dev.current
			elide: Text.ElideRight
		}

		LineIcon {
			visible: dev.current
			name: "check"
			color: Theme.accentBlue
		}
	}
}
