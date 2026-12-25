import "../.."
import "../../widgets"
import "../../SettingsModel.js" as M
import QtQuick

// The screens as they stand on the desk, in logical pixels: arrows move the chosen one to the
// next edge or alignment of the others, Tab chooses, a drag snaps to edges. Only a draft
// until Settings.arrange takes it.
Item {
	id: root

	// { name, output, label, x, y, w, h }, the parked panel left out.
	property var draft: []
	property int selected: 0
	property bool dirty: false
	// Live magnetic snap target shown while dragging a monitor tile.
	property var snapPreview: null

	// The buttons, for the mouse: Enter and Esc for the keys.
	signal applyRequested()
	signal cancelRequested()

	readonly property var box: {
		if (draft.length === 0)
			return { x: 0, y: 0, w: 1, h: 1 };
		var x0 = Math.min(...draft.map(d => d.x)), y0 = Math.min(...draft.map(d => d.y));
		var x1 = Math.max(...draft.map(d => d.x + d.w)), y1 = Math.max(...draft.map(d => d.y + d.h));
		return { x: x0, y: y0, w: x1 - x0, h: y1 - y0 };
	}
	readonly property real zoom: Math.max(0.01, Math.min((width - 48) / box.w, (height - 72) / box.h))
	readonly property real originX: (width - box.w * zoom) / 2 - box.x * zoom
	readonly property real originY: (height - 24 - box.h * zoom) / 2 - box.y * zoom
	// A screen touching none of the others: the pointer could not reach it.
	readonly property bool apart: M.apart(draft)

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
		snapPreview = null;
		dirty = false;
	}

	Connections {
		target: Settings
		function onMonitorsChanged() {
			if (root.visible && !root.dirty)
				root.load();
		}
	}

	function applyDraft(next: var): bool {
		if (!Array.isArray(next) || next.length !== draft.length)
			return false;
		var changed = next.some((d, idx) => d.x !== draft[idx].x || d.y !== draft[idx].y);
		if (!changed)
			return false;
		draft = next;
		dirty = true;
		return true;
	}

	function place(i: int, x: int, y: int): bool {
		if (!M.canPlace(draft, i, x, y))
			return false;
		var next = draft.slice();
		next[i] = Object.assign({}, draft[i], { x: x, y: y });
		return applyDraft(next);
	}

	// The next place along one axis: beside another screen, or level with its edges.
	function move(dx: int, dy: int): void {
		var stop = M.moveStop(draft, selected, dx, dy);
		if (stop) {
			place(selected, stop.x, stop.y);
			return;
		}
		var s = draft[selected];
		if (!s || draft.length < 2)
			return;
		var step = Math.max(s.w, s.h);
		applyDraft(M.placeDraft(draft, selected, s.x + dx * step, s.y + dy * step, snap / zoom));
	}

	function choose(delta: int): void {
		if (draft.length > 0)
			selected = (selected + delta + draft.length) % draft.length;
	}

	// Within this many screen pixels a dragged edge meets another's.
	readonly property int snap: 18

	function previewFor(i: int, x: real, y: real): var {
		var next = M.placeDraft(draft, i, x, y, snap / zoom);
		var item = next[i];
		return item ? { x: item.x, y: item.y, w: item.w, h: item.h } : null;
	}

	function dropAt(i: int, x: real, y: real): bool {
		return applyDraft(M.placeDraft(draft, i, x, y, snap / zoom));
	}

	function places(): var {
		return M.normalizePlaces(draft);
	}

	Rectangle {
		visible: root.snapPreview !== null
		x: root.snapPreview ? root.originX + root.snapPreview.x * root.zoom : 0
		y: root.snapPreview ? root.originY + root.snapPreview.y * root.zoom : 0
		width: root.snapPreview ? root.snapPreview.w * root.zoom : 0
		height: root.snapPreview ? root.snapPreview.h * root.zoom : 0
		radius: Theme.roundingElement
		color: Theme.alpha(Theme.accentBlue, 0.14)
		border.width: 2
		border.color: Theme.accentBlue
		z: 1
	}

	Repeater {
		model: root.draft

		delegate: Rectangle {
			id: screen
			required property var modelData
			required property int index
			readonly property bool chosen: index === root.selected
			property bool dragging: false

			function follow(): void {
				x = Qt.binding(() => root.originX + screen.modelData.x * root.zoom);
				y = Qt.binding(() => root.originY + screen.modelData.y * root.zoom);
			}

			Component.onCompleted: follow()
			width: modelData.w * root.zoom
			height: modelData.h * root.zoom
			radius: Theme.roundingElement
			// Chosen as anything on or picked is: a tint and its edge, one width.
			color: chosen ? Theme.tint() : Theme.bgHover
			border.width: Theme.hairline
			border.color: chosen ? Theme.tintBorder() : Theme.border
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
					color: screen.chosen ? Theme.accentBlue : Theme.textMain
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
				text: screen.modelData.w + "×" + screen.modelData.h + " at " + screen.modelData.x + ", " + screen.modelData.y
				tabular: true
				font.pixelSize: Theme.fontSizeTiny
				color: Theme.textDim
			}

			onXChanged: {
				if (dragging)
					root.snapPreview = root.previewFor(screen.index, (screen.x - root.originX) / root.zoom, (screen.y - root.originY) / root.zoom);
			}
			onYChanged: {
				if (dragging)
					root.snapPreview = root.previewFor(screen.index, (screen.x - root.originX) / root.zoom, (screen.y - root.originY) / root.zoom);
			}

			MouseArea {
				anchors.fill: parent
				cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
				drag.target: screen
				drag.threshold: 4
				onPressed: root.selected = screen.index
				drag.onActiveChanged: {
					if (drag.active) {
						screen.dragging = true;
						root.snapPreview = root.previewFor(screen.index, (screen.x - root.originX) / root.zoom, (screen.y - root.originY) / root.zoom);
						return;
					}
					var lx = (screen.x - root.originX) / root.zoom;
					var ly = (screen.y - root.originY) / root.zoom;
					screen.dragging = false;
					root.snapPreview = null;
					if (!root.dropAt(screen.index, lx, ly) && typeof screen.follow === "function")
						screen.follow();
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
