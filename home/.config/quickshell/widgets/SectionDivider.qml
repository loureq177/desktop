import ".."
import QtQuick
import QtQuick.Layouts

// Inline section divider: ── HEADING ──────
RowLayout {
	id: root

	property string title: ""
	spacing: 8

	Rectangle {
		Layout.preferredWidth: 12
		Layout.preferredHeight: 1
		color: Theme.tileBorder
	}

	StyledText {
		text: root.title.toUpperCase()
		font.pixelSize: Theme.fontSizeTiny
		font.bold: true
		font.letterSpacing: 1
		color: Theme.textMuted
	}

	Rectangle {
		Layout.fillWidth: true
		Layout.preferredHeight: 1
		color: Theme.tileBorder
	}
}
