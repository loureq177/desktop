import ".."
import "../widgets"
import Quickshell
import Quickshell.Wayland
import QtQuick

// Click-outside dismiss frame and subtle exit pill around an active special workspace
// (matches specials.lua's 48 px gaps_out, inset 2 px clear of resize borders).
PanelWindow {
	id: overlay

	required property var modelData
	readonly property string screenName: modelData?.name ?? ""
	readonly property string specialName: Hypr.visibleSpecialOn(modelData)
	readonly property bool active: specialName !== "" && Panels.active === "" && !Hypr.fullscreenOn(modelData)
	property real progress: 0
	property string lastSpecialName: ""
	readonly property var shownSpecial: lastSpecialName !== "" ? Prefs.findSpecial(lastSpecialName) : null
	readonly property int barOffset: Theme.barMarginY + Theme.barHeight - Theme.barGapTrim
	readonly property int margin: 46
	readonly property bool marginHovered: topArea.containsMouse || bottomArea.containsMouse || leftArea.containsMouse || rightArea.containsMouse

	onSpecialNameChanged: {
		if (specialName !== "")
			lastSpecialName = specialName;
	}
	onActiveChanged: {
		fadeAnim.stop();
		fadeAnim.to = active ? 1 : 0;
		fadeAnim.duration = active ? Theme.animNormal : Theme.animFast;
		fadeAnim.easing.type = active ? Easing.BezierSpline : Easing.OutCubic;
		fadeAnim.start();
	}

	function dismiss(): void {
		if (specialName !== "")
			Hypr.toggleSpecial(specialName, screenName);
	}

	screen: modelData
	visible: active || progress > 0
	color: "transparent"
	exclusionMode: ExclusionMode.Ignore
	exclusiveZone: 0

	WlrLayershell.layer: WlrLayer.Top
	WlrLayershell.namespace: "quickshell"
	WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

	NumberAnimation {
		id: fadeAnim
		target: overlay
		property: "progress"
		easing.bezierCurve: Theme.easeOutQuint
	}

	anchors {
		top: true
		bottom: true
		left: true
		right: true
	}

	mask: Region {
		item: overlay.active ? topStrip : null

		Region { item: overlay.active ? bottomStrip : null }
		Region { item: overlay.active ? leftStrip : null }
		Region { item: overlay.active ? rightStrip : null }
	}

	Item {
		id: topStrip
		x: 0
		y: overlay.barOffset
		width: parent.width
		height: overlay.margin

		MouseArea {
			id: topArea
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: overlay.dismiss()
		}

		Rectangle {
			id: exitPill
			anchors.centerIn: parent
			width: pillRow.implicitWidth + 20
			height: Math.min(overlay.margin - 12, Theme.controlHeightSmall + 2)
			radius: height / 2
			color: overlay.marginHovered ? Theme.surfaceHover : Theme.surface
			border.color: overlay.marginHovered ? Theme.tileBorderHover : Theme.tileBorder
			border.width: Theme.hairline
			scale: 0.94 + 0.06 * overlay.progress
			opacity: overlay.progress * (overlay.marginHovered ? 1.0 : 0.85)
			transform: Translate { y: (1 - overlay.progress) * -10 }

			Behavior on color { ColorAnimation { duration: Theme.animFast } }
			Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

			Row {
				id: pillRow
				anchors.centerIn: parent
				spacing: 8

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: overlay.shownSpecial?.icon ?? ""
					day: Panels.now.getDate()
					size: 14
					color: Theme.accentBlue
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: overlay.shownSpecial?.title || overlay.lastSpecialName
					font.pixelSize: Theme.fontSizeSmall
					font.bold: true
					color: Theme.textMain
				}

				HotkeyHint {
					anchors.verticalCenter: parent.verticalCenter
					key: "Super + `"
					lit: overlay.marginHovered
				}

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: "x"
					size: 13
					color: overlay.marginHovered ? Theme.textMain : Theme.textDim
				}
			}
		}
	}

	Item {
		id: bottomStrip
		x: 0
		y: parent.height - overlay.margin
		width: parent.width
		height: overlay.margin

		MouseArea {
			id: bottomArea
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: overlay.dismiss()
		}
	}

	Item {
		id: leftStrip
		x: 0
		y: overlay.barOffset + overlay.margin
		width: overlay.margin
		height: Math.max(0, parent.height - overlay.barOffset - overlay.margin * 2)

		MouseArea {
			id: leftArea
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: overlay.dismiss()
		}
	}

	Item {
		id: rightStrip
		x: parent.width - overlay.margin
		y: overlay.barOffset + overlay.margin
		width: overlay.margin
		height: Math.max(0, parent.height - overlay.barOffset - overlay.margin * 2)

		MouseArea {
			id: rightArea
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onClicked: overlay.dismiss()
		}
	}
}
