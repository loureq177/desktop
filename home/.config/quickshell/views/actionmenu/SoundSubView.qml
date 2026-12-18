import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts

// Per-app playback levels, output devices, microphone level and input devices.
SubViewPage {
	id: root

	title: "Sound"
	subtitle: Audio.muted ? "Muted" : ""
	enabledState: !Audio.muted
	toggleKey: "S"
	spacing: 6
	onToggleRequested: Audio.toggleMute()

	readonly property var streams: visible ? Audio.streams : []
	readonly property var outputs: visible ? Audio.devices(true) : []
	readonly property var inputs: visible ? Audio.devices(false) : []
	property int navRow: 0
	readonly property int outputsStart: streams.length
	readonly property int micRow: outputsStart + outputs.length
	readonly property int rowCount: streams.length + outputs.length + 1 + inputs.length

	onRowCountChanged: {
		if (navRow >= rowCount)
			navRow = Math.max(0, rowCount - 1);
	}

	function pick(i: int): void {
		if (i < outputsStart)
			Audio.toggleStreamMute(streams[i]);
		else if (i < micRow)
			Audio.choose(outputs[i - outputsStart].value);
		else if (i > micRow)
			Audio.choose(inputs[i - micRow - 1].value);
		else
			Audio.toggleInputMute();
	}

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
		} else if (side !== 0 && navRow < outputsStart) {
			var st = streams[navRow];
			if (st)
				Audio.setStreamVolume(st, Audio.streamVolume(st) + 2 * side);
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
		Layout.topMargin: 2
		font.pixelSize: Theme.fontSizeTiny
		font.bold: true
		font.letterSpacing: 0.6
		color: Theme.textDim
	}

	component AppRow: Rectangle {
		id: appRow

		required property var modelData
		required property int index
		readonly property bool ready: modelData?.ready ?? false
		readonly property bool muted: modelData?.audio?.muted ?? false
		readonly property int vol: Math.round(Math.min(1, modelData?.audio?.volume ?? 0) * 100)
		readonly property string title: Audio.streamTitle(modelData)
		readonly property string subtitle: Audio.streamSubtitle(modelData)
		readonly property string appIcon: Audio.streamIcon(modelData)
		readonly property bool selected: root.navRow === index

		Layout.fillWidth: true
		Layout.preferredHeight: 58
		radius: Theme.roundingElement
		color: Theme.raised
		border.color: Theme.tileBorder
		border.width: Theme.hairline

		ListHighlight { selected: appRow.selected }
		HoverSelect { onSelected: root.navRow = appRow.index }

		MouseArea {
			anchors.fill: parent
			onClicked: root.navRow = appRow.index
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 8
			anchors.rightMargin: 12
			spacing: 10
			z: 1

			Rectangle {
				id: muteBadge
				Layout.preferredWidth: 38
				Layout.preferredHeight: 38
				radius: Theme.roundingSubtle
				color: muteArea.containsMouse ? Theme.hoverBg : "transparent"
				border.color: muteArea.containsMouse ? Theme.tileBorderHover : Theme.tileBorder
				border.width: Theme.hairline
				opacity: appRow.ready ? 1.0 : 0.4

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				IconImage {
					anchors.centerIn: parent
					visible: appRow.appIcon !== "" && !appRow.muted
					implicitSize: 22
					source: appRow.appIcon
					asynchronous: true
				}

				LineIcon {
					anchors.centerIn: parent
					visible: appRow.appIcon === "" || appRow.muted
					name: appRow.muted ? "volume-x" : appRow.vol <= 1 ? "volume" : appRow.vol <= 50 ? "volume-1" : "volume-2"
					size: 20
					color: appRow.muted ? Theme.textDim : Theme.accentBlue
				}

				MouseArea {
					id: muteArea
					anchors.fill: parent
					enabled: appRow.ready
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						root.navRow = appRow.index;
						Audio.toggleStreamMute(appRow.modelData);
					}
				}
			}

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 6
				opacity: appRow.ready ? 1.0 : 0.4

				RowLayout {
					Layout.fillWidth: true
					spacing: 6

					StyledText {
						text: appRow.title
						font.pixelSize: Theme.fontSizeSmall
						font.bold: true
						color: appRow.muted ? Theme.textDim : Theme.textMain
						elide: Text.ElideRight
						Layout.maximumWidth: appRow.subtitle !== "" ? 160 : 280
					}

					StyledText {
						visible: appRow.subtitle !== ""
						Layout.fillWidth: true
						text: "· " + appRow.subtitle
						font.pixelSize: Theme.fontSizeTiny
						color: Theme.textDim
						elide: Text.ElideRight
					}

					Item {
						visible: appRow.subtitle === ""
						Layout.fillWidth: true
					}

					StyledText {
						text: !appRow.ready ? "…" : appRow.muted ? "Muted" : appRow.vol + "%"
						tabular: true
						font.pixelSize: Theme.fontSizeSmall
						font.bold: true
						color: appRow.muted ? Theme.textDim : Theme.textMain
					}
				}

				Item {
					Layout.fillWidth: true
					Layout.preferredHeight: 16
					enabled: appRow.ready

					Rectangle {
						id: appTrack
						anchors.left: parent.left
						anchors.right: parent.right
						anchors.verticalCenter: parent.verticalCenter
						height: appSlideArea.pressed ? 12 : 10
						radius: height / 2
						color: Theme.track
						border.color: appSlideArea.containsMouse || appSlideArea.pressed ? Theme.tileBorderHover : Theme.tileBorder
						border.width: Theme.hairline
						clip: true

						Behavior on height { NumberAnimation { duration: Theme.animFast } }
						Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

						Rectangle {
							anchors.left: parent.left
							anchors.top: parent.top
							anchors.bottom: parent.bottom
							width: parent.width * Math.max(0, Math.min(100, appRow.vol)) / 100
							radius: parent.radius
							color: appRow.muted ? Theme.textDim : Theme.accentBlue

							Behavior on width {
								enabled: !appSlideArea.pressed
								NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
							}
							Behavior on color { ColorAnimation { duration: Theme.animFast } }
						}

						MouseArea {
							id: appSlideArea
							anchors.fill: parent
							anchors.topMargin: -4
							anchors.bottomMargin: -4
							hoverEnabled: true
							cursorShape: Qt.PointingHandCursor
							preventStealing: true
							onPressed: mouse => {
								root.navRow = appRow.index;
								Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appTrack.width * 100)));
							}
							onPositionChanged: mouse => {
								if (pressed)
									Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, mouse.x / appTrack.width * 100)));
							}
						}
					}
				}
			}
		}

		WheelSteps {
			z: 1
			onStepped: delta => {
				if (appRow.ready) {
					root.navRow = appRow.index;
					Audio.setStreamVolume(appRow.modelData, Math.max(0, Math.min(100, appRow.vol - 2 * delta)));
				}
			}
		}
	}

	component DeviceRow: Rectangle {
		id: dev

		required property var modelData
		required property int index
		property bool sink: false
		property int row: 0
		readonly property bool current: modelData.value === (sink ? Audio.sink?.id : Audio.source?.id)

		Layout.fillWidth: true
		Layout.preferredHeight: Theme.rowHeightDrawer
		radius: Theme.roundingElement
		color: current ? Theme.tint(Theme.accentBlue) : Theme.raised
		border.color: current ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		ListHighlight { selected: root.navRow === dev.row }
		HoverSelect { onSelected: root.navRow = dev.row }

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

	Heading {
		visible: root.streams.length > 0
		text: "APPS"
	}

	Repeater {
		model: root.streams

		AppRow {}
	}

	Rectangle {
		visible: root.streams.length > 0
		Layout.fillWidth: true
		Layout.topMargin: 6
		Layout.bottomMargin: 2
		Layout.preferredHeight: 1
		color: Theme.border
	}

	Heading { text: "OUTPUT" }

	Repeater {
		model: root.outputs

		DeviceRow {
			sink: true
			row: root.outputsStart + index
		}
	}

	Rectangle {
		Layout.fillWidth: true
		Layout.topMargin: 6
		Layout.bottomMargin: 2
		Layout.preferredHeight: 1
		color: Theme.border
	}

	Heading { text: "MICROPHONE" }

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
