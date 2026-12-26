import "../.."
import "../../widgets"
import "../../SettingsModel.js" as M
import QtQuick

// Displays in logical pixels: drag with live magnetic edge-snapping (never overlapping or
// losing declarative bindings), or move with arrows and Tab. Applied only on Enter / Apply.
Item {
	id: root

	// { name, output, label, x, y, w, h }, active monitors only.
	property var draft: []
	property int selected: 0
	property bool dirty: false

	// Active drag state (purely declarative — tile x/y bindings are never overwritten by drag.target).
	property int dragIndex: -1
	property int dragX: 0
	property int dragY: 0
	property var frozenBox: null

	signal applyRequested()
	signal cancelRequested()

	readonly property var box: {
		if (draft.length === 0)
			return { x: 0, y: 0, w: 1, h: 1 };
		var x0 = Math.min(...draft.map(d => d.x)), y0 = Math.min(...draft.map(d => d.y));
		var x1 = Math.max(...draft.map(d => d.x + d.w)), y1 = Math.max(...draft.map(d => d.y + d.h));
		return { x: x0, y: y0, w: Math.max(1, x1 - x0), h: Math.max(1, y1 - y0) };
	}
	// Keep canvas framing stable while dragging so the screen under the pointer never jumps.
	readonly property var viewBox: frozenBox ?? box
	readonly property real zoom: Math.max(0.01, Math.min((width - 64) / viewBox.w, (height - 88) / viewBox.h))
	readonly property real originX: (width - viewBox.w * zoom) / 2 - viewBox.x * zoom
	readonly property real originY: (height - 28 - viewBox.h * zoom) / 2 - viewBox.y * zoom
	readonly property bool apart: M.apart(draft)

	// Screen-pixel snap reach for aligning edges and centers while dragging.
	readonly property int snap: 18

	function load(): void {
		var list = Settings.monitors.filter(m => M.isActiveMonitor(m)).map(m => {
			var sz = M.logicalSize(m);
			return {
				name: m.name,
				output: M.displayOutput(m),
				label: M.displayName(m),
				x: m.x,
				y: m.y,
				w: sz.w,
				h: sz.h,
				focused: m.focused
			};
		});
		draft = list;
		selected = Math.max(0, list.findIndex(d => d.focused));
		dragIndex = -1;
		frozenBox = null;
		dirty = false;
	}

	function commit(i: int, x: int, y: int): void {
		draft = M.commitMove(draft, i, x, y);
		dirty = true;
	}

	function beginDrag(i: int): void {
		if (i < 0 || i >= draft.length)
			return;
		frozenBox = box;
		dragIndex = i;
		dragX = draft[i].x;
		dragY = draft[i].y;
	}

	function updateDrag(rawX: real, rawY: real): void {
		if (dragIndex < 0 || dragIndex >= draft.length)
			return;
		var p = M.snapped(draft, dragIndex, rawX, rawY, snap / zoom);
		dragX = p.x;
		dragY = p.y;
	}

	function endDrag(applyMove: bool): void {
		var i = dragIndex;
		var tx = dragX, ty = dragY;
		dragIndex = -1;
		frozenBox = null;
		if (applyMove && i >= 0 && i < draft.length)
			commit(i, tx, ty);
	}

	function move(dx: int, dy: int): void {
		if (dragIndex >= 0)
			return;
		var stop = M.moveStop(draft, selected, dx, dy);
		if (stop)
			commit(selected, stop.x, stop.y);
	}

	function choose(delta: int): void {
		if (draft.length > 0 && dragIndex < 0)
			selected = (selected + delta + draft.length) % draft.length;
	}

	function places(): var {
		return M.normalizePlaces(draft);
	}

	Repeater {
		model: root.draft

		delegate: Rectangle {
			id: screen
			required property var modelData
			required property int index
			readonly property bool chosen: index === root.selected
			readonly property bool dragging: index === root.dragIndex
			readonly property int logicalX: dragging ? root.dragX : modelData.x
			readonly property int logicalY: dragging ? root.dragY : modelData.y

			x: root.originX + logicalX * root.zoom
			y: root.originY + logicalY * root.zoom
			width: modelData.w * root.zoom
			height: modelData.h * root.zoom
			radius: Theme.roundingElement
			color: chosen || dragging ? Theme.tint() : Theme.bgHover
			border.width: dragging ? 2 : Theme.hairline
			border.color: chosen || dragging ? Theme.tintBorder() : Theme.border
			z: dragging ? 2 : chosen ? 1 : 0

			Column {
				anchors.left: parent.left
				anchors.top: parent.top
				anchors.margins: 10
				width: parent.width - 20
				spacing: 2

				StyledText {
					width: parent.width
					text: screen.modelData.name
					font.bold: true
					color: screen.chosen || screen.dragging ? Theme.accentBlue : Theme.textMain
					elide: Text.ElideRight
				}

				StyledText {
					width: parent.width
					visible: screen.modelData.label !== screen.modelData.name
					text: screen.modelData.label
					font.pixelSize: Theme.fontSizeTiny
					color: Theme.textDim
					elide: Text.ElideRight
				}
			}

			StyledText {
				anchors.left: parent.left
				anchors.bottom: parent.bottom
				anchors.margins: 10
				text: screen.modelData.w + "×" + screen.modelData.h + " at " + screen.logicalX + ", " + screen.logicalY
				tabular: true
				font.pixelSize: Theme.fontSizeTiny
				color: Theme.textDim
			}

			MouseArea {
				anchors.fill: parent
				cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
				property real pressMouseX: 0
				property real pressMouseY: 0
				property int startX: 0
				property int startY: 0
				property bool moved: false

				onPressed: mouse => {
					root.selected = screen.index;
					var pt = mapToItem(root, mouse.x, mouse.y);
					pressMouseX = pt.x;
					pressMouseY = pt.y;
					startX = screen.modelData.x;
					startY = screen.modelData.y;
					moved = false;
				}
				onPositionChanged: mouse => {
					if (!pressed || root.draft.length < 2)
						return;
					var pt = mapToItem(root, mouse.x, mouse.y);
					if (!moved && Math.hypot(pt.x - pressMouseX, pt.y - pressMouseY) < 4)
						return;
					if (!moved) {
						moved = true;
						root.beginDrag(screen.index);
					}
					root.updateDrag(
						startX + (pt.x - pressMouseX) / root.zoom,
						startY + (pt.y - pressMouseY) / root.zoom
					);
				}
				onReleased: {
					if (moved) {
						moved = false;
						root.endDrag(true);
					}
				}
				onCanceled: {
					if (moved) {
						moved = false;
						root.endDrag(false);
					}
				}
			}
		}
	}

	StyledText {
		anchors.left: parent.left
		anchors.right: buttons.visible ? buttons.left : parent.right
		anchors.rightMargin: 12
		anchors.verticalCenter: buttons.verticalCenter
		horizontalAlignment: buttons.visible ? Text.AlignLeft : Text.AlignHCenter
		elide: Text.ElideRight
		text: root.draft.length < 2 ? "One screen: nothing to arrange"
			: root.apart ? "A screen touches none of the others: the pointer can't reach it"
			: "←↑↓→: move · Tab: next screen · Drag with the mouse · Enter: apply · Esc: cancel"
		font.pixelSize: Theme.fontSizeTiny
		color: root.apart ? Theme.warning : Theme.textDim
	}

	Row {
		id: buttons
		anchors.right: parent.right
		anchors.bottom: parent.bottom
		spacing: 8
		visible: root.dirty

		TextButton {
			text: "Cancel"
			onClicked: root.cancelRequested()
		}

		TextButton {
			primary: true
			text: "Apply"
			enabled: !root.apart
			opacity: enabled ? 1 : 0.45
			onClicked: root.applyRequested()
		}
	}
}
