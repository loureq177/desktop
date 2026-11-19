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
	property bool iconInteractive: false
	signal selectRequested()
	signal iconClicked()
	// Percent a notch of the wheel moves it.
	property int wheelStep: 5
	signal scrubbed(real v)
	// Its settings elsewhere: a "›" at the end opens them.
	property string pageName: ""
	signal pageRequested()
	// Its letter, as a tile's: shown in the corner.
	property string key: ""

	Layout.fillWidth: true
	Layout.preferredHeight: 48
	radius: Theme.roundingElement
	color: "transparent"

	FadeHighlight {
		selected: row.current
	}

	HoverSelect {
		onSelected: row.selectRequested()
	}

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

		Rectangle {
			Layout.preferredWidth: 40
			Layout.preferredHeight: 40
			radius: Theme.roundingSubtle
			color: iconArea.containsMouse ? Theme.hoverBg : "transparent"
			border.color: iconArea.containsMouse ? Theme.tileBorderHover : Theme.tileBorder
			border.width: 1
			opacity: row.ready ? 1.0 : 0.4

			LineIcon {
				anchors.centerIn: parent
				name: row.icon
				size: 22
				color: row.muted ? Theme.textDim : Theme.accentBlue
			}

			MouseArea {
				id: iconArea
				anchors.fill: parent
				enabled: row.iconInteractive
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: row.iconClicked()
			}
		}

		Item {
			Layout.fillWidth: true
			Layout.preferredHeight: 48
			Layout.alignment: Qt.AlignVCenter
			enabled: row.ready
			// Not `enabled`: a closing drawer turns that off for all it holds.
			opacity: row.ready ? 1.0 : 0.4

			Rectangle {
				id: track
				anchors.left: parent.left
				anchors.right: parent.right
				anchors.verticalCenter: parent.verticalCenter
				height: slideArea.pressed ? 17 : 15
				// As the icon box beside it: both sit on the row.
				radius: Theme.roundingSubtle
				color: Theme.bgHover
				border.color: slideArea.containsMouse || slideArea.pressed ? Theme.tileBorderHover : Theme.tileBorder
				border.width: 1
				clip: true

				Behavior on height {
					NumberAnimation { duration: Theme.animFast }
				}
				Behavior on border.color {
					ColorAnimation { duration: Theme.animFast }
				}

				Rectangle {
					anchors.left: parent.left
					anchors.top: parent.top
					anchors.bottom: parent.bottom
					width: parent.width * Math.max(0, Math.min(100, row.value)) / 100
					radius: parent.radius
					color: row.muted ? Theme.textDim : Theme.accentBlue

					Behavior on color {
						ColorAnimation { duration: Theme.animFast }
					}
				}

				MouseArea {
					id: slideArea
					anchors.fill: parent
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					preventStealing: true
					onPressed: mouse => row.scrubbed(Math.max(0, Math.min(100, mouse.x / track.width * 100)))
					onPositionChanged: mouse => {
						if (pressed)
							row.scrubbed(Math.max(0, Math.min(100, mouse.x / track.width * 100)));
					}
				}
			}
		}

		StyledText {
			Layout.preferredWidth: 56
			horizontalAlignment: Text.AlignRight
			text: row.label
			mono: true
			font.pixelSize: Theme.fontSizeSmall
			font.bold: true
		}

		// Kept empty on a row without a page: the tracks line up.
		Rectangle {
			id: pageButton
			Layout.preferredWidth: 24
			Layout.preferredHeight: 40
			radius: Theme.roundingSubtle
			color: pageArea.containsMouse ? Theme.hoverBg : "transparent"
			opacity: row.pageName !== "" ? 1 : 0

			StyledText {
				anchors.centerIn: parent
				// Raised over the letter under it, as on a tile.
				anchors.verticalCenterOffset: row.key !== "" ? -5 : 0
				text: "›"
				font.bold: true
				color: pageArea.containsMouse || row.current ? Theme.textMain : Theme.textDim
			}

			MouseArea {
				id: pageArea
				anchors.fill: parent
				enabled: row.pageName !== ""
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: row.pageRequested()
			}

			Tip {
				text: row.pageName + "  ·  O"
				visible: pageArea.containsMouse
				x: pageButton.width - width
				y: pageButton.height + 6
			}
		}
	}

	HotkeyHint {
		anchors.right: parent.right
		anchors.bottom: parent.bottom
		anchors.rightMargin: 16
		anchors.bottomMargin: 4
		key: row.key
		lit: row.current
	}

	// A notch of the wheel moves as far as H / L.
	WheelSteps {
		z: 1
		onStepped: delta => {
			if (row.ready)
				row.scrubbed(Math.max(0, Math.min(100, Math.round(row.value) - row.wheelStep * delta)));
		}
	}
}
