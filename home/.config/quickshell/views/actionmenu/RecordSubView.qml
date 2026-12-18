import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import QtQuick
import QtQuick.Layouts

// Screen recording setup and live mid-recording controls for computer audio, microphone, and webcam.
SubViewPage {
	id: root

	readonly property bool customMode: Prefs.values.recordMode === "custom"
	readonly property bool portalCapture: Modes.recording ? Modes.recordingPortal : customMode

	title: "Record screen"
	subtitle: Modes.recording ? "Recording in progress"
		: customMode ? "Window, workspace or region" : "Current monitor"
	showToggle: false
	spacing: 6

	readonly property var modes: [
		{ id: "screen", text: "Screen", icon: "monitor", hotkey: "S" },
		{ id: "custom", text: "Custom", icon: "screen-share", hotkey: "C" }
	]
	readonly property var sources: [
		{ kind: "audio", text: "Computer audio", icon: "volume-2", hotkey: "A", on: Modes.recordingAudio, disabled: false },
		{ kind: "mic", text: "Microphone", icon: "mic", hotkey: "M", on: Modes.recordingMic, disabled: false },
		{ kind: "cam", text: "Webcam", icon: "webcam", hotkey: "W", on: !root.portalCapture && Modes.recordingCam, disabled: root.portalCapture }
	]
	property int navRow: 0
	readonly property int modeOffset: Modes.recording ? 0 : 1
	readonly property int actionRow: modeOffset + sources.length
	readonly property int rowCount: actionRow + 1

	function setMode(mode: string): void {
		if (!Modes.recording)
			Prefs.set("recordMode", mode === "custom" ? "custom" : "screen");
	}

	function nextMode(): void {
		setMode(customMode ? "screen" : "custom");
	}

	function flip(kind: string): void {
		if (kind === "cam" && portalCapture)
			return;
		var cur = kind === "audio" ? Modes.recordingAudio : kind === "mic" ? Modes.recordingMic : Modes.recordingCam;
		Modes.setRecordSource(kind, !cur);
	}

	function triggerAction(): void {
		if (Modes.recording)
			Modes.stopRecording();
		else
			Modes.startRecording();
	}

	onVisibleChanged: {
		if (visible)
			navRow = 0;
	}
	onRowCountChanged: {
		if (navRow >= rowCount)
			navRow = Math.max(0, rowCount - 1);
	}

	Keys.onPressed: event => {
		var key = event.key;
		var row = ListNav.step(event, rowCount, navRow);
		if (row >= 0) {
			navRow = row;
		} else if ((key === Qt.Key_Tab || key === Qt.Key_Backtab) && !Modes.recording) {
			event.isAutoRepeat || root.nextMode();
		} else if (key === Qt.Key_S && !Modes.recording) {
			event.isAutoRepeat || root.setMode("screen");
		} else if (key === Qt.Key_C && !Modes.recording) {
			event.isAutoRepeat || root.setMode("custom");
		} else if (key === Qt.Key_A) {
			event.isAutoRepeat || root.flip("audio");
		} else if (key === Qt.Key_M) {
			event.isAutoRepeat || root.flip("mic");
		} else if (key === Qt.Key_W) {
			event.isAutoRepeat || root.flip("cam");
		} else if (key === Qt.Key_Space) {
			if (!event.isAutoRepeat) {
				if (!Modes.recording && navRow === 0)
					root.nextMode();
				else if (navRow < actionRow)
					root.flip(sources[navRow - modeOffset].kind);
				else
					root.triggerAction();
			}
		} else if (key === Qt.Key_Return || key === Qt.Key_Enter) {
			event.isAutoRepeat || root.triggerAction();
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	// Capture target: current monitor immediately, or Hyprland's portal picker (window, workspace, region).
	RowLayout {
		visible: !Modes.recording
		Layout.fillWidth: true
		Layout.preferredHeight: Theme.rowHeightDrawer
		spacing: 6

		Repeater {
			model: root.modes

			delegate: Rectangle {
				id: seg

				required property var modelData
				readonly property bool active: (modelData.id === "custom") === root.customMode

				Layout.fillWidth: true
				Layout.fillHeight: true
				radius: Theme.roundingElement
				color: active ? Theme.tint(Theme.accentBlue) : segArea.containsMouse ? Theme.hoverBg : Theme.raised
				border.color: active ? Theme.tintBorder(Theme.accentBlue) : Theme.tileBorder
				border.width: Theme.hairline

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				ListHighlight { selected: !Modes.recording && root.navRow === 0 && seg.active }
				HoverSelect { onSelected: root.navRow = 0 }

				Row {
					anchors.centerIn: parent
					spacing: 6

					LineIcon {
						anchors.verticalCenter: parent.verticalCenter
						name: seg.modelData.icon
						size: 16
						color: seg.active ? Theme.accentBlue : Theme.textDim
					}

					StyledText {
						anchors.verticalCenter: parent.verticalCenter
						text: seg.modelData.text
						font.pixelSize: Theme.fontSizeSmall
						font.bold: seg.active
						color: seg.active ? Theme.textMain : Theme.textDim
					}
				}

				HotkeyHint {
					anchors.right: parent.right
					anchors.verticalCenter: parent.verticalCenter
					anchors.rightMargin: 12
					key: seg.modelData.hotkey
					lit: (!Modes.recording && root.navRow === 0 && seg.active) || segArea.containsMouse
				}

				MouseArea {
					id: segArea
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onClicked: {
						root.navRow = 0;
						root.setMode(seg.modelData.id);
					}
				}
			}
		}
	}

	Rectangle {
		visible: !Modes.recording
		Layout.fillWidth: true
		Layout.topMargin: 4
		Layout.bottomMargin: 4
		Layout.preferredHeight: 1
		color: Theme.border
	}

	Repeater {
		model: root.sources

		delegate: Rectangle {
			id: opt

			required property var modelData
			required property int index
			readonly property int rowIndex: root.modeOffset + index
			readonly property bool selected: root.navRow === rowIndex

			Layout.fillWidth: true
			Layout.preferredHeight: Theme.rowHeightDrawer
			radius: Theme.roundingElement
			color: !modelData.disabled && optArea.containsMouse ? Theme.hoverBg : "transparent"
			opacity: modelData.disabled ? 0.42 : 1.0

			Behavior on color { ColorAnimation { duration: Theme.animFast } }
			Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

			ListHighlight { selected: opt.selected }
			HoverSelect { onSelected: root.navRow = opt.rowIndex }

			MouseArea {
				id: optArea
				anchors.fill: parent
				enabled: !opt.modelData.disabled
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: {
					root.navRow = opt.rowIndex;
					root.flip(opt.modelData.kind);
				}
			}

			RowLayout {
				anchors.fill: parent
				anchors.leftMargin: 12
				anchors.rightMargin: 4
				spacing: 10

				LineIcon {
					name: opt.modelData.icon
					size: 18
					color: opt.modelData.on ? (Modes.recording ? Theme.critical : Theme.accentBlue) : Theme.textDim
				}

				StyledText {
					Layout.fillWidth: true
					text: opt.modelData.text
					color: opt.modelData.on ? Theme.textMain : Theme.textDim
					elide: Text.ElideRight
				}

				HotkeyHint {
					visible: !opt.modelData.disabled
					key: opt.modelData.hotkey
					lit: opt.selected
				}

				Toggle {
					on: opt.modelData.on
					tone: Modes.recording ? Theme.critical : Theme.accentBlue
					interactive: !opt.modelData.disabled
					onToggled: {
						root.navRow = opt.rowIndex;
						root.flip(opt.modelData.kind);
					}
				}
			}
		}
	}

	Item {
		Layout.fillWidth: true
		Layout.topMargin: 6
		Layout.preferredHeight: Theme.rowHeightDrawer

		TextButton {
			anchors.fill: parent
			primary: !Modes.recording
			danger: Modes.recording
			icon: Modes.recording ? "circle-stop" : "video"
			text: Modes.recording ? "Stop recording" : "Start recording"
			key: "Enter"
			onClicked: root.triggerAction()

			ListHighlight {
				selected: root.navRow === root.actionRow
			}
			HoverSelect {
				onSelected: root.navRow = root.actionRow
			}
		}
	}
}
