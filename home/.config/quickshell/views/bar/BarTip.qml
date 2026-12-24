import "../.."
import "../../widgets"
import Quickshell
import QtQuick

// Delayed hover tooltip popup anchored to a bar item.
PopupWindow {
	id: tipWin

	required property Item target
	property bool bottom: false
	property bool shown: false
	property string text: ""
	property bool up: false
	property real targetWidth: 0

	Binding on targetWidth { value: tipWin.target.width; when: tipWin.shown; restoreMode: Binding.RestoreNone }
	anchor.item: target
	anchor.rect.x: 0
	anchor.rect.y: bottom ? -6 : target.height + 6
	anchor.rect.width: targetWidth
	anchor.rect.height: 1
	anchor.edges: bottom ? Edges.Bottom : Edges.Top
	anchor.gravity: bottom ? Edges.Top : Edges.Bottom
	color: "transparent"
	implicitWidth: tipCard.width
	implicitHeight: tipCard.height
	mask: Region {}
	visible: up || tipCard.opacity > 0

	onShownChanged: {
		if (shown)
			tipDelay.restart();
		else {
			tipDelay.stop();
			up = false;
		}
	}

	Timer { id: tipDelay; interval: 200; onTriggered: tipWin.up = true }

	Rectangle {
		id: tipCard
		width: tipLabel.implicitWidth + 20
		height: tipLabel.implicitHeight + 16
		color: Theme.surface
		border.color: Theme.border
		border.width: Theme.borderSize > 1 ? 1 : Theme.borderSize
		radius: Theme.roundingElement
		opacity: tipWin.up ? 1 : 0
		Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		StyledText { id: tipLabel; anchors.centerIn: parent; text: tipWin.text; font.pixelSize: Theme.fontSizeSmall }
	}
}
