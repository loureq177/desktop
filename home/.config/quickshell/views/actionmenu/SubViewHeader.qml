import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

RowLayout {
	id: root

	property string title: ""
	property string subtitle: ""
	property bool enabledState: false
	property bool isScanning: false
	property color tone: Theme.accentBlue
	// The key that flips the switch, shown beside it.
	property string toggleKey: ""

	signal backClicked()
	signal toggleClicked()

	Layout.fillWidth: true
	// Fixed: the subtitle coming and going ("Scanning…") moves nothing under it.
	Layout.preferredHeight: 40
	spacing: 10

	IconButton {
		icon: "arrow-left"
		iconSize: 18
		onClicked: root.backClicked()
	}

	ColumnLayout {
		spacing: 0

		StyledText {
			text: root.title
			font.pixelSize: Theme.fontSizeLarge
			font.bold: true
		}

		StyledText {
			visible: root.subtitle !== ""
			text: root.subtitle
			mono: true
			font.pixelSize: Theme.fontSizeTiny
			color: root.isScanning ? Theme.accentBlue : Theme.textDim
		}
	}

	Item {
		Layout.fillWidth: true
	}

	HotkeyHint {
		key: root.toggleKey
	}

	Toggle {
		on: root.enabledState
		tone: root.tone
		interactive: true
		onToggled: root.toggleClicked()
	}
}
