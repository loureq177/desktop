import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

// A form under a page's list: its title, what it asks for and the two buttons (one with no
// `acceptText`).
Rectangle {
	id: root

	property string title: ""
	property string acceptText: ""
	property string cancelText: "Cancel"
	property bool busy: false
	default property alias content: fields.data

	signal accepted()
	signal cancelled()

	Keys.onEscapePressed: root.cancelled()

	Layout.fillWidth: true
	radius: Theme.roundingElement
	color: Theme.raised
	// A plain edge: the field in it takes the accent while it is typed in.
	border.color: Theme.tileBorderHover
	border.width: Theme.hairline
	implicitHeight: column.implicitHeight + 2 * column.anchors.margins

	ColumnLayout {
		id: column
		anchors.fill: parent
		anchors.margins: 12
		spacing: 10

		// No X of its own: Cancel is the way out.
		StyledText {
			Layout.fillWidth: true
			text: root.title
			font.pixelSize: Theme.fontSizeSmall
			font.bold: true
			elide: Text.ElideRight
		}

		ColumnLayout {
			id: fields
			Layout.fillWidth: true
			spacing: 10
		}

		RowLayout {
			Layout.fillWidth: true
			spacing: 8

			Item { Layout.fillWidth: true }

			TextButton {
				text: root.cancelText
				onClicked: root.cancelled()
			}

			TextButton {
				visible: root.acceptText !== ""
				primary: true
				opacity: root.busy ? 0.6 : 1.0
				text: root.acceptText
				onClicked: root.accepted()
			}
		}
	}
}
