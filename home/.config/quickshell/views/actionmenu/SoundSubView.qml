import "../.."
import "../../widgets"
import "../../widgets/ListNav.js" as ListNav
import "."
import QtQuick
import QtQuick.Layouts

// Where the sound plays, which microphone listens and how loud.
FocusScope {
	id: root

	signal backRequested()

	readonly property var outputs: visible ? Audio.devices(true) : []
	readonly property var inputs: visible ? Audio.devices(false) : []
	// The keyboard's row: the outputs, the microphone's slider, the inputs.
	property int navRow: 0
	readonly property int micRow: outputs.length
	readonly property int rowCount: outputs.length + 1 + inputs.length

	function pick(i: int): void {
		if (i < micRow)
			Audio.choose(outputs[i].value);
		else if (i > micRow)
			Audio.choose(inputs[i - micRow - 1].value);
		else
			Audio.toggleInputMute();
	}

	implicitHeight: column.implicitHeight
	onVisibleChanged: {
		if (visible)
			navRow = 0;
	}

	Keys.onPressed: event => {
		var key = event.key;
		var row = ListNav.step(event, rowCount, navRow);
		var side = key === Qt.Key_H || key === Qt.Key_Left ? -1 : key === Qt.Key_L || key === Qt.Key_Right ? 1 : 0;
		if (row >= 0) {
			navRow = row;
		} else if (side !== 0 && navRow === micRow) {
			Audio.setInputVolume(Audio.inputVolume + 2 * side);
		} else if (key === Qt.Key_Return || key === Qt.Key_Enter || key === Qt.Key_Space) {
			event.isAutoRepeat || pick(navRow);
		} else if (key === Qt.Key_M) {
			event.isAutoRepeat || Audio.toggleInputMute();
		} else if (key === Qt.Key_S) {
			event.isAutoRepeat || Audio.toggleMute();
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	component Heading: StyledText {
		Layout.topMargin: 4
		font.pixelSize: Theme.fontSizeTiny
		font.bold: true
		color: Theme.textDim
	}

	component DeviceRow: Rectangle {
		id: dev

		required property var modelData
		required property int index
		property int row: 0
		readonly property bool current: modelData.value === (modelData.sink ? Audio.sink?.id : Audio.source?.id)

		Layout.fillWidth: true
		Layout.preferredHeight: Theme.rowHeightDrawer
		radius: Theme.roundingElement
		color: current ? Theme.tint(Theme.accentBlue) : Theme.raised
		border.color: current ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
		border.width: Theme.hairline

		FadeHighlight {
			selected: root.navRow === dev.row
		}

		HoverSelect {
			onSelected: root.navRow = dev.row
		}

		MouseArea {
			anchors.fill: parent
			cursorShape: Qt.PointingHandCursor
			onClicked: root.pick(dev.row)
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 12
			anchors.rightMargin: 12
			spacing: 10

			StyledText {
				Layout.fillWidth: true
				text: dev.modelData.label
				elide: Text.ElideRight
			}

			LineIcon {
				visible: dev.current
				name: "check"
				color: Theme.accentBlue
			}
		}
	}

	ColumnLayout {
		id: column
		anchors.left: parent.left
		anchors.right: parent.right
		spacing: 6

		SubViewHeader {
			Layout.fillWidth: true
			Layout.bottomMargin: 6
			title: "Sound"
			subtitle: Audio.muted ? "Muted" : ""
			enabledState: !Audio.muted
			toggleKey: "S"
			onBackClicked: root.backRequested()
			onToggleClicked: Audio.toggleMute()
		}

		Rectangle {
			Layout.fillWidth: true
			Layout.preferredHeight: 1
			Layout.bottomMargin: 6
			color: Theme.border
		}

		Heading {
			text: "Output"
		}

		Repeater {
			model: root.outputs.map(d => Object.assign({ sink: true }, d))

			DeviceRow {
				row: index
			}
		}

		Heading {
			text: "Microphone"
		}

		SliderRow {
			current: root.navRow === root.micRow
			icon: Audio.inputMuted ? "mic-off" : "mic"
			label: Audio.inputMuted ? "Muted" : Audio.inputVolume + "%"
			ready: Audio.source?.ready ?? false
			muted: Audio.inputMuted
			value: Audio.inputVolume
			iconInteractive: true
			wheelStep: 2
			key: "M"
			onSelectRequested: root.navRow = root.micRow
			onIconClicked: Audio.toggleInputMute()
			onScrubbed: v => Audio.setInputVolume(v)
		}

		Repeater {
			model: root.inputs

			DeviceRow {
				row: root.micRow + 1 + index
			}
		}
	}
}
