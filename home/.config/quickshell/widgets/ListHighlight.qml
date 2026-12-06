import ".."
import QtQuick

// Selection highlight: pass `view` for a sliding highlight tracking view.currentItem,
// or omit `view` and bind `selected` for an in-place fading highlight on the parent item.
Rectangle {
	id: root

	property var view: null
	property bool over: false
	property bool selected: false

	property Item item: view ? view.currentItem : null
	readonly property Item area: item?.highlightArea ?? item
	property bool gliding: false

	function attach(): void {
		if (view)
			parent = view.contentItem;
	}
	Component.onCompleted: attach()
	onViewChanged: attach()
	onItemChanged: {
		if (!item)
			gliding = false;
		else if (!gliding)
			Qt.callLater(() => root.gliding = root.item !== null);
	}

	z: view ? (over ? 2 : 0) : 0
	opacity: view ? 1.0 : (selected ? 1.0 : 0.0)
	visible: view ? item !== null : opacity > 0.0
	x: view ? (item ? item.x + (area === item ? 0 : area.x) : 0) : 0
	y: view ? (item ? item.y + (area === item ? 0 : area.y) : 0) : 0
	width: view ? (area?.width ?? 0) : (parent?.width ?? 0)
	height: view ? (area?.height ?? 0) : (parent?.height ?? 0)
	radius: view ? Theme.roundingElement : (parent?.radius ?? Theme.roundingElement)
	color: Theme.selectionBg
	border.color: Theme.selectionBorder
	border.width: Theme.hairline

	Behavior on opacity { enabled: !root.view; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on x { enabled: root.view !== null && root.gliding && root.visible; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on y { enabled: root.view !== null && root.gliding && root.visible; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on width { enabled: root.view !== null && root.gliding && root.visible; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
	Behavior on height { enabled: root.view !== null && root.gliding && root.visible; NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
}
