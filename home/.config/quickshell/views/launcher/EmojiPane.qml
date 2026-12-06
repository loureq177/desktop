import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Controls

// The emoji, a grid of them, the most used first; Enter types the one picked into the
// focused window and copies it. The search field names it.
LauncherPane {
	id: pane

	property var emojis: []

	function caption(raw: string): string {
		var seen = {};
		var words = [];
		for (const w of String(raw || "").replace(/_/g, " ").split(/\s+/)) {
			if (!w || seen[w])
				continue;
			seen[w] = true;
			words.push(w);
			if (words.length >= 4)
				break;
		}
		return words.join(" ");
	}

	icon: "smile"
	// The one picked, by name: in place of the placeholder, or after what is typed.
	placeholder: current ? current.e + "  " + caption(current.k) : "Search emoji…"
	hint: current ? placeholder : ""
	grid: true
	preferredHeight: count === 0 ? 72 : Math.ceil(count / columns) * cellHeight

	readonly property var items: {
		var needle = query.trim().toLowerCase();
		var found = emojis.filter(it => it?.e && String(it.k || "").toLowerCase().includes(needle));
		// Stable: the rest keep the table's order.
		var used = found.filter(it => Prefs.usageScore("emoji:" + it.e) > 0).sort((a, b) => Prefs.usageScore("emoji:" + b.e) - Prefs.usageScore("emoji:" + a.e));
		return used.length === 0 ? found : used.concat(found.filter(it => Prefs.usageScore("emoji:" + it.e) === 0));
	}
	readonly property int count: items.length
	// Seven whole rows in the launcher's height: none half-clipped at the bottom.
	readonly property int cell: 80
	readonly property int cellHeight: Math.floor(Theme.listHeight / 7)
	// Room on the right for the scroll bar.
	readonly property int columns: Math.max(1, Math.floor((width - 12) / cell))
	readonly property var current: items[cells.currentIndex] ?? null

	function step(delta: int, repeat: bool): void {
		cells.currentIndex = ListNav.wrap(cells.currentIndex, delta * columns, count, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
		cells.currentIndex = ListNav.wrap(cells.currentIndex, delta, count, repeat);
	}

	function activate(): void {
		cells.activated(cells.currentIndex);
	}

	function opened(): void {
		cells.positionViewAtBeginning();
		cells.currentIndex = 0;
	}

	onQueryChanged: cells.currentIndex = 0

	FileView {
		path: Quickshell.shellDir + "/emojis.json"
		onLoaded: {
			try {
				pane.emojis = JSON.parse(text());
			} catch (e) {
				pane.emojis = [];
			}
		}
	}

	GridView {
		id: cells

		signal activated(int index)

		anchors.top: parent.top
		anchors.bottom: parent.bottom
		anchors.horizontalCenter: parent.horizontalCenter
		width: pane.columns * pane.cell
		clip: true
		cellWidth: pane.cell
		cellHeight: pane.cellHeight
		model: pane.items
		highlightFollowsCurrentItem: false
		onCurrentIndexChanged: scrolling.reveal(currentIndex)
		onActivated: index => {
			var emoji = pane.items[index]?.e;
			if (!emoji)
				return;
			Panels.close("launcher");
			Prefs.noteUsage("emoji:" + emoji);
			Quickshell.execDetached([Commands.bin + "clipboard", "type", emoji]);
		}

		ListHighlight {
			view: cells
		}

		ScrollBar.vertical: ThinScrollBar {
			parent: pane
			anchors.top: cells.top
			anchors.bottom: cells.bottom
			anchors.right: parent.right
		}

		WheelScroll {
			id: scrolling
			flickable: cells
		}

		delegate: ListRow {
			required property var modelData
			width: pane.cell
			height: pane.cellHeight
			inset: 3

			Text {
				anchors.centerIn: parent
				text: parent.modelData.e
				font.pixelSize: 46
			}
		}
	}

	EmptyState {
		visible: pane.count === 0
		anchors.centerIn: parent
		icon: pane.emojis.length === 0 ? "smile" : "search"
		text: pane.emojis.length === 0 ? "Loading emojis…" : "Nothing matches"
	}
}
