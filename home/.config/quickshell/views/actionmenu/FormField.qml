import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

// One field of a FormCard; `secret` hides what is typed, with an eye to show it.
Rectangle {
	id: root

	property alias text: inputField.text
	readonly property bool focused: inputField.activeFocus
	property string placeholder: ""
	property bool secret: false
	property bool shown: false

	signal accepted()

	function focusInput(): void {
		inputField.forceActiveFocus();
	}

	function selectAll(): void {
		inputField.selectAll();
	}

	Layout.fillWidth: true
	Layout.preferredHeight: 36
	radius: Theme.roundingSubtle
	color: Theme.glass(Theme.bgCard)
	border.color: inputField.activeFocus ? Theme.accentBlue : Theme.border
	border.width: inputField.activeFocus ? 1 : Theme.hairline

	RowLayout {
		anchors.fill: parent
		anchors.leftMargin: 10
		anchors.rightMargin: 8
		spacing: 6

		TextInput {
			id: inputField
			Layout.fillWidth: true
			renderType: TextInput.NativeRendering
			echoMode: root.secret && !root.shown ? TextInput.Password : TextInput.Normal
			font.family: Theme.fontMono
			font.pixelSize: Theme.fontSizeSmall
			color: Theme.textMain
			selectionColor: Theme.accentBlue
			clip: true
			onAccepted: root.accepted()

			StyledText {
				text: root.placeholder
				mono: true
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textMuted
				visible: !inputField.text && !inputField.activeFocus
				anchors.verticalCenter: parent.verticalCenter
			}
		}

		IconButton {
			visible: root.secret
			Layout.preferredWidth: Theme.controlHeightSmall
			Layout.preferredHeight: Theme.controlHeightSmall
			icon: root.shown ? "eye-off" : "eye"
			outlined: false
			onClicked: root.shown = !root.shown
		}
	}
}
