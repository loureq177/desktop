import "../.."
import "../../widgets"
import QtQuick
import QtQuick.Layouts

Rectangle {
	id: row

	property bool current: false
	property string icon: ""
	property string label: ""
	property bool ready: false
	property bool muted: false
	property real value: 0
	property bool showMeter: false
	property real level: 0
	property real displayLevel: 0
	property color tone: Theme.accentBlue
	property color levelTone: Theme.accentGreen

	onLevelChanged: {
		var target = muted ? 0 : Math.max(0, Math.min(1, level));
		meterAnim.stop();
		meterAnim.duration = target > displayLevel ? 70 : 240;
		meterAnim.to = target;
		meterAnim.start();
	}
	onMutedChanged: {
		if (muted) {
			meterAnim.stop();
			displayLevel = 0;
		}
	}

	NumberAnimation {
		id: meterAnim
		target: row
		property: "displayLevel"
		easing.type: Easing.OutCubic
	}
	property bool iconInteractive: false
	property int wheelStep: 5
	property string pageName: ""
	property string key: ""

	signal selectRequested()
	signal iconClicked()
	signal scrubbed(real v)
	signal pageRequested()

	Layout.fillWidth: true
	Layout.preferredHeight: row.showMeter ? 52 : 48
	radius: Theme.roundingElement
	color: "transparent"

	ListHighlight { selected: row.current }
	HoverSelect { onSelected: row.selectRequested() }

	MouseArea {
		anchors.fill: parent
		onClicked: row.selectRequested()
	}

	RowLayout {
		anchors.fill: parent
		anchors.leftMargin: 4
		anchors.rightMargin: 8
		spacing: 10
		z: 1

		IconButton {
			Layout.preferredWidth: 40
			Layout.preferredHeight: 40
			icon: row.icon
			iconSize: 22
			iconColor: row.muted ? Theme.textDim : row.tone
			outlined: row.iconInteractive
			enabled: row.iconInteractive
			opacity: row.ready ? 1.0 : 0.4
			onClicked: row.iconClicked()
		}

		Item {
			id: sliderHit
			Layout.fillWidth: true
			Layout.preferredHeight: row.showMeter ? 52 : 48
			Layout.alignment: Qt.AlignVCenter
			enabled: row.ready
			opacity: row.ready ? 1.0 : 0.4

			readonly property real fraction: Math.max(0, Math.min(100, row.value)) / 100

			Rectangle {
				id: track
				anchors.left: parent.left
				anchors.right: parent.right
				y: row.showMeter
					? Math.round((parent.height - height - 8) / 2)
					: Math.round((parent.height - height) / 2)
				height: slideArea.pressed ? 16 : 14
				radius: height / 2
				color: Theme.track
				border.color: slideArea.containsMouse || slideArea.pressed ? Theme.tileBorderHover : Theme.tileBorder
				border.width: Theme.hairline
				clip: true

				Behavior on height { NumberAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				Rectangle {
					anchors.left: parent.left
					anchors.top: parent.top
					anchors.bottom: parent.bottom
					width: parent.width * sliderHit.fraction
					radius: parent.radius
					color: row.muted ? Theme.textDim : row.tone

					Behavior on width {
						enabled: !slideArea.pressed
						NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
					}
					Behavior on color { ColorAnimation { duration: Theme.animFast } }
				}
			}

			Rectangle {
				id: sliderThumb
				anchors.verticalCenter: track.verticalCenter
				x: Math.max(0, Math.min(sliderHit.width - width, sliderHit.width * sliderHit.fraction - width / 2))
				width: 18
				height: 18
				radius: 9
				scale: slideArea.pressed ? 1.18 : (slideArea.containsMouse || row.current) ? 1.08 : 1.0
				color: Theme.textStrong
				border.color: row.muted ? Theme.textDim : row.tone
				border.width: 2

				Behavior on x {
					enabled: !slideArea.pressed
					NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
				}
				Behavior on scale { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
			}

			MouseArea {
				id: slideArea
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				preventStealing: true
				onPressed: mouse => {
					row.selectRequested();
					row.scrubbed(Math.max(0, Math.min(100, mouse.x / sliderHit.width * 100)));
				}
				onPositionChanged: mouse => {
					if (pressed)
						row.scrubbed(Math.max(0, Math.min(100, mouse.x / sliderHit.width * 100)));
				}
			}

			Rectangle {
				visible: row.showMeter
				anchors.left: track.left
				anchors.right: track.right
				anchors.top: track.bottom
				anchors.topMargin: 5
				height: 4
				radius: 2
				color: Theme.track
				clip: true

				Rectangle {
					anchors.left: parent.left
					anchors.top: parent.top
					anchors.bottom: parent.bottom
					width: parent.width * row.displayLevel
					radius: parent.radius
					color: row.muted ? "transparent" : (row.displayLevel > 0.88 ? Theme.warning : row.levelTone)
				}
			}
		}

		StyledText {
			Layout.preferredWidth: Math.round(56 * Theme.fontSizeSmall / 14)
			horizontalAlignment: Text.AlignRight
			text: row.label
			tabular: true
			font.pixelSize: Theme.fontSizeSmall
			font.bold: true
		}

		HotkeyHint {
			key: row.key
			lit: row.current
		}

		// Kept empty on a row without a page so slider tracks stay aligned.
		IconButton {
			id: pageButton
			Layout.preferredWidth: 24
			Layout.preferredHeight: 40
			hitPadding: 8
			icon: "chevron-right"
			iconSize: 16
			iconColor: hovered || row.current ? Theme.textMain : Theme.textDim
			outlined: false
			enabled: row.pageName !== ""
			opacity: enabled ? 1 : 0
			onClicked: row.pageRequested()

			Tip {
				text: row.pageName + " · O"
				visible: pageButton.hovered
				x: pageButton.width - width
				y: pageButton.height + 6
			}
		}
	}

	WheelSteps {
		z: 1
		onStepped: delta => {
			if (row.ready)
				row.scrubbed(Math.max(0, Math.min(100, Math.round(row.value) - row.wheelStep * delta)));
		}
	}
}
