import ".."
import QtQuick

// A setting's value at the end of its row: switch, swatch, number in its range or
// choice; blue when set in the settings. Arrows and level bars also work with the pointer.
Row {
	id: root

	required property var setting
	property bool selected: false

	signal stepRequested(int delta)
	signal valueSet(var value)

	readonly property string kind: setting?.kind ?? ""
	readonly property bool changed: setting ? Settings.changed(setting) : false
	readonly property bool steppable: kind === "enum" && !setting?.stepless
	readonly property color tint: changed ? Theme.accentBlue : selected ? Theme.textMain : Theme.textDim
	readonly property real fraction: setting && (kind === "int" || kind === "float") && setting.min !== null && setting.max !== null && setting.max > setting.min
		? Math.max(0, Math.min(1, (Number(setting.value) - setting.min) / (setting.max - setting.min))) : -1

	function scrub(x: real, w: real): void {
		if (!setting || w <= 0)
			return;
		var raw = setting.min + Math.max(0, Math.min(1, x / w)) * (setting.max - setting.min);
		var step = setting.step || 1;
		var snapped = Math.round((raw - setting.min) / step) * step + setting.min;
		var clamped = Math.max(setting.min, Math.min(setting.max, snapped));
		root.valueSet(kind === "int" ? Math.round(clamped) : Number(clamped.toFixed(4)));
	}

	spacing: 8

	// Changed boolean settings: a toggle is already blue when on, so a dot marks the override.
	Rectangle {
		visible: root.kind === "bool" && root.changed
		anchors.verticalCenter: parent.verticalCenter
		width: 6
		height: 6
		radius: 3
		color: Theme.accentBlue
	}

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

	Item {
		visible: root.kind === "enum"
		anchors.verticalCenter: parent.verticalCenter
		implicitWidth: prevArrow.implicitWidth + 6
		implicitHeight: 24

		StyledText {
			id: prevArrow
			anchors.centerIn: parent
			text: "‹"
			color: prevArea.containsMouse ? Theme.textMain : Theme.textDim
			opacity: root.selected && root.steppable ? 1 : 0
		}

		MouseArea {
			id: prevArea
			anchors.fill: parent
			enabled: root.selected && root.steppable
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: root.stepRequested(-1)
		}
	}

	StyledText {
		visible: root.kind !== "bool"
		anchors.verticalCenter: parent.verticalCenter
		width: Math.min(implicitWidth, 340)
		elide: Text.ElideRight
		textFormat: Text.PlainText
		text: root.setting ? Settings.display(root.setting) : ""
		mono: true
		font.pixelSize: Theme.fontSizeSmall
		color: root.tint
	}

	Item {
		id: nextWrap
		visible: root.kind === "enum"
		anchors.verticalCenter: parent.verticalCenter
		implicitWidth: nextArrow.implicitWidth + 6
		implicitHeight: 24

		StyledText {
			id: nextArrow
			anchors.centerIn: parent
			text: "›"
			color: nextArea.containsMouse ? Theme.textMain : Theme.textDim
			opacity: root.selected && root.steppable ? 1 : 0
		}

		MouseArea {
			id: nextArea
			anchors.fill: parent
			enabled: root.selected && root.steppable
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: root.stepRequested(1)
		}
	}

	Item {
		visible: root.fraction >= 0
		anchors.verticalCenter: parent.verticalCenter
		width: 68
		height: 24

		Level {
			id: levelBar
			anchors.verticalCenter: parent.verticalCenter
			width: parent.width
			height: levelArea.containsMouse || levelArea.pressed ? 6 : 4
			radius: height / 2
			value: root.fraction
			fill: root.changed || levelArea.containsMouse || levelArea.pressed ? Theme.accentBlue : Theme.textDim
		}

		MouseArea {
			id: levelArea
			anchors.fill: parent
			hoverEnabled: true
			preventStealing: true
			cursorShape: Qt.PointingHandCursor
			onPressed: mouse => root.scrub(mouse.x, width)
			onPositionChanged: mouse => {
				if (pressed)
					root.scrub(mouse.x, width);
			}
		}

		WheelSteps {
			onStepped: delta => root.stepRequested(-delta)
		}
	}

	// The room of a choice's "›" at every row's end: the values end in one column.
	Item {
		visible: root.kind !== "enum"
		width: nextWrap.implicitWidth
		height: 1
	}
}
