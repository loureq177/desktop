import ".."
import QtQuick
import QtQuick.Layouts

// What shows where a list has nothing: an icon and a line, the same in every panel.
ColumnLayout {
	property string icon: ""
	property string text: ""

	spacing: 10

	LineIcon {
		visible: parent.icon !== ""
		Layout.alignment: Qt.AlignHCenter
		name: parent.icon
		size: 44
		color: Theme.textMuted
	}

	StyledText {
		Layout.alignment: Qt.AlignHCenter
		text: parent.text
		font.bold: true
		color: Theme.textDim
	}
}
