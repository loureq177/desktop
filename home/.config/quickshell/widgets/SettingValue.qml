import ".."
import QtQuick

// A setting's value at the end of its row: switch, swatch, number in its range or
// choice; blue when set in the settings.
Row {
	id: root

	required property var setting
	property bool selected: false

	readonly property string kind: setting?.kind ?? ""
	readonly property bool changed: setting ? Settings.changed(setting) : false
	readonly property color tint: changed ? Theme.accentBlue : selected ? Theme.textMain : Theme.textDim
	readonly property real fraction: setting && (kind === "int" || kind === "float") && setting.min !== null && setting.max !== null && setting.max > setting.min
		? Math.max(0, Math.min(1, (Number(setting.value) - setting.min) / (setting.max - setting.min))) : -1

	spacing: 8

	Toggle {
		visible: root.kind === "bool"
		anchors.verticalCenter: parent.verticalCenter
		on: !!root.setting?.value
	}

	Rectangle {
		readonly property string swatch: root.setting ? Settings.swatch(root.setting) : ""
		visible: swatch !== ""
		anchors.verticalCenter: parent.verticalCenter
		width: 14
		height: 14
		radius: width / 2
		color: swatch || "transparent"
		border.color: Theme.tileBorderHover
		border.width: 1
	}

	StyledText {
		visible: root.kind === "enum"
		anchors.verticalCenter: parent.verticalCenter
		text: "‹"
		color: Theme.textDim
		opacity: root.selected && !root.setting?.stepless ? 1 : 0
	}

	StyledText {
		visible: root.kind !== "bool"
		anchors.verticalCenter: parent.verticalCenter
		width: Math.min(implicitWidth, 200)
		elide: Text.ElideRight
		textFormat: Text.PlainText
		text: root.setting ? Settings.display(root.setting) : ""
		mono: true
		font.pixelSize: Theme.fontSizeSmall
		color: root.tint
	}

	StyledText {
		id: nextArrow
		visible: root.kind === "enum"
		anchors.verticalCenter: parent.verticalCenter
		text: "›"
		color: Theme.textDim
		opacity: root.selected && !root.setting?.stepless ? 1 : 0
	}

	Level {
		visible: root.fraction >= 0
		anchors.verticalCenter: parent.verticalCenter
		width: 56
		value: root.fraction
		fill: root.changed ? Theme.accentBlue : Theme.textDim
	}

	// The room of a choice's "›" at every row's end: the values end in one column.
	Item {
		visible: root.kind !== "enum"
		width: nextArrow.implicitWidth
		height: 1
	}
}
