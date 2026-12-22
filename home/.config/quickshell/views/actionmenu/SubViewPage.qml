import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Shared shell for ActionsDrawer subviews: optional header with back button, title/subtitle,
// toggle switch, hairline divider, and a ColumnLayout body (scrolling automatically on compact screens).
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
	default property alias body: bodyCol.data

	signal backRequested()
	signal toggleRequested()

	implicitHeight: {
		var head = page.showHeader ? headerRow.implicitHeight + headerRule.implicitHeight + 24 : 0;
		var h = head + bodyCol.implicitHeight;
		if (minHeight > 0)
			h = Math.max(minHeight, h);
		if (maxHeight > 0)
			h = Math.min(maxHeight, h);
		return h;
	}

	ColumnLayout {
		anchors.fill: parent
		spacing: 0

		RowLayout {
			id: headerRow
			visible: page.showHeader
			Layout.fillWidth: true
			Layout.preferredHeight: 40
			Layout.bottomMargin: 12
			spacing: 10

			IconButton {
				icon: "arrow-left"
				iconSize: 18
				hitPadding: 5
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
			id: headerRule
			visible: page.showHeader
			Layout.fillWidth: true
			Layout.preferredHeight: 1
			Layout.bottomMargin: 12
			color: Theme.border
		}

		Flickable {
			id: bodyFlick
			Layout.fillWidth: true
			Layout.fillHeight: true
			contentWidth: width
			contentHeight: page.fillHeight ? height : bodyCol.implicitHeight
			interactive: !page.fillHeight && contentHeight > height + 1
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			ScrollBar.vertical: ThinScrollBar {}

			WheelScroll {
				flickable: bodyFlick
				visible: bodyFlick.interactive
				enabled: bodyFlick.interactive
			}

			ColumnLayout {
				id: bodyCol
				width: bodyFlick.width
				height: page.fillHeight ? bodyFlick.height : implicitHeight
				spacing: page.spacing
			}
		}
	}
}
