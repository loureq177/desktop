import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

// Sectioned emoji grid with calm text category tabs and a dedicated Recent section;
// Tab / Shift+Tab jumps categories, arrows / Ctrl+HJKL move cells, Enter inserts.
LauncherPane {
	id: pane

	property var emojis: []
	property int colIndex: 0

	readonly property var allCategories: [
		{ key: "recent", label: "Recent", heading: "Recent" },
		{ key: "smileys", label: "Smileys", heading: "Smileys & Emotion" },
		{ key: "people", label: "People", heading: "People & Body" },
		{ key: "animals", label: "Nature", heading: "Animals & Nature" },
		{ key: "food", label: "Food", heading: "Food & Drink" },
		{ key: "travel", label: "Travel", heading: "Travel & Places" },
		{ key: "activities", label: "Activity", heading: "Activities" },
		{ key: "objects", label: "Objects", heading: "Objects" },
		{ key: "symbols", label: "Symbols", heading: "Symbols" },
		{ key: "flags", label: "Flags", heading: "Flags" }
	]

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

	function chunk(items: var, cols: int, group: string, heading: string): var {
		var out = [];
		for (var i = 0; i < items.length; i += cols) {
			out.push({
				group: group,
				heading: i === 0 ? heading : "",
				cells: items.slice(i, i + cols)
			});
		}
		return out;
	}

	readonly property string needle: query.trim().toLowerCase()
	readonly property bool browsing: needle === ""
	readonly property int cellTarget: 80
	readonly property int cellHeight: 74
	readonly property int headingHeight: Theme.fontSizeTiny + 12
	readonly property int tabBarHeight: Theme.controlHeight
	readonly property int columns: Math.max(1, Math.floor((width - 12) / cellTarget))

	readonly property var recentEmojis: {
		if (!pane.visible || emojis.length === 0)
			return [];
		return emojis
			.filter(it => it?.e && Prefs.usageScore("emoji:" + it.e) > 0)
			.sort((a, b) => Prefs.usageScore("emoji:" + b.e) - Prefs.usageScore("emoji:" + a.e))
			.slice(0, columns * 2);
	}

	readonly property var categories: allCategories.filter(c => c.key !== "recent" || recentEmojis.length > 0)

	readonly property var searchResult: {
		if (!pane.visible || emojis.length === 0 || needle === "")
			return { rows: [], total: 0 };
		var tokens = needle.split(/\s+/).filter(t => t !== "");
		var found = emojis.filter(it => {
			if (!it?.e)
				return false;
			var hay = String(it.k || "").toLowerCase();
			return tokens.every(t => hay.includes(t));
		});
		var cols = pane.columns;
		var used = found.filter(it => Prefs.usageScore("emoji:" + it.e) > 0)
			.sort((a, b) => Prefs.usageScore("emoji:" + b.e) - Prefs.usageScore("emoji:" + a.e));
		var rest = found.filter(it => Prefs.usageScore("emoji:" + it.e) === 0);
		var built = used.length > 0 && rest.length > 0
			? chunk(used, cols, "recent", "Recent").concat(chunk(rest, cols, "matches", "Matches"))
			: chunk(used.length > 0 ? used : rest, cols, "matches", "");
		return { rows: built, total: found.length };
	}

	readonly property var rows: {
		if (!pane.visible || emojis.length === 0)
			return [];
		if (needle !== "")
			return searchResult.rows;
		var cols = pane.columns;
		var out = recentEmojis.length > 0 ? chunk(recentEmojis, cols, "recent", "Recent") : [];
		for (var c of allCategories) {
			if (c.key === "recent")
				continue;
			var items = emojis.filter(it => it?.e && it.g === c.key);
			if (items.length > 0)
				out = out.concat(chunk(items, cols, c.key, c.heading));
		}
		return out;
	}

	readonly property var currentRow: rows[list.currentIndex] ?? null
	readonly property var current: currentRow ? (currentRow.cells[Math.min(colIndex, currentRow.cells.length - 1)] ?? null) : null
	readonly property string activeGroup: currentRow?.group ?? categories[0]?.key ?? ""

	icon: "smile"
	placeholder: current ? current.e + "  " + caption(current.k) : "Search emoji…"
	hint: current ? placeholder : ""
	grid: true
	preferredHeight: Theme.listHeight

	function clampCol(rowIdx: int): void {
		var row = rows[rowIdx];
		if (row && colIndex >= row.cells.length)
			colIndex = Math.max(0, row.cells.length - 1);
	}

	function step(delta: int, repeat: bool): void {
		if (rows.length === 0)
			return;
		var next = ListNav.wrap(list.currentIndex, delta, rows.length, repeat);
		list.currentIndex = next;
		clampCol(next);
	}

	function stepColumn(delta: int, repeat: bool): void {
		if (rows.length === 0)
			return;
		var row = rows[list.currentIndex];
		if (!row)
			return;
		var nextCol = Math.min(colIndex, row.cells.length - 1) + delta;
		if (nextCol >= 0 && nextCol < row.cells.length) {
			colIndex = nextCol;
			return;
		}
		var nextRow = ListNav.wrap(list.currentIndex, delta > 0 ? 1 : -1, rows.length, repeat);
		if (nextRow === list.currentIndex)
			return;
		list.currentIndex = nextRow;
		colIndex = delta > 0 ? 0 : Math.max(0, rows[nextRow].cells.length - 1);
	}

	function jumpToCategory(key: string): void {
		var idx = rows.findIndex(r => r.group === key);
		if (idx < 0)
			return;
		colIndex = 0;
		list.jumpTo(idx);
	}

	function tab(delta: int, repeat: bool): void {
		if (!browsing || categories.length <= 1) {
			stepColumn(delta, repeat);
			return;
		}
		var i = categories.findIndex(c => c.key === activeGroup);
		var next = ListNav.wrap(i < 0 ? 0 : i, delta, categories.length, repeat);
		jumpToCategory(categories[next].key);
	}

	function pick(emoji: string): void {
		if (!emoji)
			return;
		Panels.close("launcher");
		Prefs.noteUsage("emoji:" + emoji);
		Quickshell.execDetached([Commands.bin + "clipboard", "type", emoji]);
	}

	function activate(): void {
		if (current?.e)
			pick(current.e);
	}

	function opened(): void {
		colIndex = 0;
		list.currentIndex = 0;
		list.positionViewAtBeginning();
	}

	onRowsChanged: {
		if (slots.count > rows.length)
			slots.remove(rows.length, slots.count - rows.length);
		else if (slots.count < rows.length)
			slots.append(Array.from({ length: rows.length - slots.count }, () => ({})));
		if (rows.length === 0) {
			colIndex = 0;
		} else if (list.currentIndex >= rows.length) {
			list.currentIndex = 0;
			colIndex = 0;
		} else {
			clampCol(list.currentIndex);
		}
	}
	Component.onCompleted: rowsChanged()

	onQueryChanged: {
		colIndex = 0;
		list.currentIndex = 0;
		list.positionViewAtBeginning();
	}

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

	// Fixed-height header strip: text category tabs while browsing, quiet match count while searching.
	Item {
		id: headerBar
		anchors {
			top: parent.top
			left: parent.left
			right: parent.right
		}
		height: pane.tabBarHeight

		Row {
			visible: pane.browsing && pane.rows.length > 0
			anchors.centerIn: parent
			spacing: 4

			Repeater {
				model: pane.categories

				delegate: Item {
					id: catTab
					required property var modelData
					readonly property bool active: pane.activeGroup === modelData.key

					width: catLabel.implicitWidth + 16
					height: headerBar.height

					StyledText {
						id: catLabel
						anchors.centerIn: parent
						text: catTab.modelData.label
						font.pixelSize: Theme.fontSizeSmall
						font.bold: catTab.active
						color: catTab.active ? Theme.accentBlue : catArea.containsMouse ? Theme.textMain : Theme.textDim
					}

					Rectangle {
						anchors {
							horizontalCenter: parent.horizontalCenter
							bottom: parent.bottom
						}
						width: catTab.active ? catLabel.implicitWidth : 0
						height: 2
						radius: 1
						color: Theme.accentBlue
					}

					MouseArea {
						id: catArea
						anchors.fill: parent
						hoverEnabled: true
						cursorShape: Qt.PointingHandCursor
						onClicked: pane.jumpToCategory(catTab.modelData.key)
					}
				}
			}
		}

		StyledText {
			visible: !pane.browsing
			anchors {
				left: parent.left
				leftMargin: 12
				verticalCenter: parent.verticalCenter
			}
			text: pane.searchResult.total === 0 ? "No matches"
				: pane.searchResult.total === 1 ? "1 match"
				: pane.searchResult.total + " matches"
			tabular: true
			font.pixelSize: Theme.fontSizeSmall
			color: Theme.textDim
		}

		Rectangle {
			anchors {
				left: parent.left
				right: parent.right
				bottom: parent.bottom
			}
			height: 1
			color: Theme.tileBorder
		}
	}

	SelectList {
		id: list
		anchors {
			top: headerBar.bottom
			topMargin: 6
			left: parent.left
			right: parent.right
			bottom: parent.bottom
		}
		wrap: true
		// Stable slot model so typing never destroys and recreates emoji rows.
		model: ListModel {
			id: slots
		}
		onMovementEnded: {
			if (!pane.browsing || count === 0)
				return;
			var cur = currentItem;
			if (cur && cur.y + cur.height >= contentY && cur.y <= contentY + height)
				return;
			var topIdx = indexAt(10, contentY + pane.headingHeight + 4);
			if (topIdx >= 0 && topIdx < count) {
				currentIndex = topIdx;
				pane.clampCol(topIdx);
			}
		}
		onActivated: index => {
			var row = pane.rows[index];
			if (!row)
				return;
			var item = row.cells[Math.min(pane.colIndex, row.cells.length - 1)];
			if (item?.e)
				pane.pick(item.e);
		}

		delegate: Item {
			id: emojiRow
			required property int index

			readonly property var rowData: pane.rows[index] ?? ({ group: "", heading: "", cells: [] })
			readonly property bool selected: ListView.isCurrentItem
			readonly property string heading: rowData.heading ?? ""
			readonly property int topInset: heading !== "" ? pane.headingHeight : 0
			readonly property real cellWidth: width / pane.columns
			readonly property Item highlightArea: selected && rowData.cells.length > 0 ? cellSpot : null

			width: list.rowWidth
			height: pane.cellHeight + topInset

			Item {
				id: cellSpot
				x: Math.min(pane.colIndex, Math.max(0, emojiRow.rowData.cells.length - 1)) * emojiRow.cellWidth + 3
				y: emojiRow.topInset + 3
				width: emojiRow.cellWidth - 6
				height: pane.cellHeight - 6
			}

			// Section divider matching ResultList: ── RECENT ────── / ── SMILEYS & EMOTION ──────
			RowLayout {
				visible: emojiRow.heading !== ""
				width: parent.width
				height: pane.headingHeight
				spacing: 8

				Rectangle {
					Layout.preferredWidth: 12
					Layout.preferredHeight: 1
					color: Theme.tileBorder
				}

				StyledText {
					text: emojiRow.heading.toUpperCase()
					font.pixelSize: Theme.fontSizeTiny
					font.bold: true
					font.letterSpacing: 1
					color: Theme.textMuted
				}

				Rectangle {
					Layout.fillWidth: true
					Layout.preferredHeight: 1
					color: Theme.tileBorder
				}
			}

			Row {
				y: emojiRow.topInset

				Repeater {
					model: emojiRow.rowData.cells

					delegate: Item {
						id: cell
						required property var modelData
						required property int index

						width: emojiRow.cellWidth
						height: pane.cellHeight

						HoverSelect {
							enabled: !list.dragging
							onSelected: {
								list.currentIndex = emojiRow.index;
								pane.colIndex = cell.index;
							}
						}

						Press {
							id: cellPress
							target: glyph
							depth: 0.9
						}

						MouseArea {
							anchors.fill: parent
							cursorShape: Qt.PointingHandCursor
							onPressed: cellPress.restart()
							onClicked: {
								list.currentIndex = emojiRow.index;
								pane.colIndex = cell.index;
								pane.pick(cell.modelData.e);
							}
						}

						Text {
							id: glyph
							anchors.centerIn: parent
							text: cell.modelData.e
							font.pixelSize: 42
						}
					}
				}
			}
		}
	}

	EmptyState {
		visible: pane.rows.length === 0
		anchors.centerIn: parent
		icon: pane.emojis.length === 0 ? "smile" : "search"
		text: pane.emojis.length === 0 ? "Loading emojis…" : "Nothing matches"
	}
}
