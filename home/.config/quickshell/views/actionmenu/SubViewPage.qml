import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

// Shared shell for ActionsDrawer subviews: optional header with back button, title/subtitle,
// toggle switch, hairline divider, and a ColumnLayout body.
FocusScope {
	id: page

	property string title: ""
	property string subtitle: ""
	property bool enabledState: false
	property bool isScanning: false
	property color tone: Theme.accentBlue
	property string toggleKey: ""
	property bool showHeader: true
	property bool showToggle: true
	property int spacing: 12
	property bool fillHeight: false
	property int minHeight: 0
	property int maxHeight: 0
	default property alias body: column.data

	signal backRequested()
	signal toggleRequested()

	implicitHeight: {
		var h = column.implicitHeight;
		if (minHeight > 0)
			h = Math.max(minHeight, h);
		if (maxHeight > 0)
			h = Math.min(maxHeight, h);
		return h;
	}

	ColumnLayout {
		id: column
		anchors.left: parent.left
		anchors.right: parent.right
		anchors.top: parent.top
		anchors.bottom: page.fillHeight ? parent.bottom : undefined
		spacing: page.spacing

		RowLayout {
			visible: page.showHeader
			Layout.fillWidth: true
			Layout.preferredHeight: 40
			Layout.bottomMargin: Math.max(0, 12 - page.spacing)
			spacing: 10

			IconButton {
				icon: "arrow-left"
				iconSize: 18
				onClicked: page.backRequested()
			}

			ColumnLayout {
				spacing: 0

				StyledText {
					text: page.title
					font.pixelSize: Theme.fontSizeLarge
					font.bold: true
				}

				StyledText {
					visible: page.subtitle !== ""
					text: page.subtitle
					tabular: true
					font.pixelSize: Theme.fontSizeTiny
					color: page.isScanning ? Theme.accentBlue : Theme.textDim
				}
			}

			Item {
				Layout.fillWidth: true
			}

			HotkeyHint {
				visible: page.showToggle && page.toggleKey !== ""
				key: page.toggleKey
			}

			Toggle {
				visible: page.showToggle
				on: page.enabledState
				tone: page.tone
				interactive: true
				onToggled: page.toggleRequested()
			}
		}

		Rectangle {
			visible: page.showHeader
			Layout.fillWidth: true
			Layout.preferredHeight: 1
			Layout.bottomMargin: Math.max(0, 12 - page.spacing)
			color: Theme.border
		}
	}
}
