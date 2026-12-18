import "../.."
import "../../Search.js" as Search
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Layouts

// Sectioned emoji picker with pill category tabs, live scroll-spy, ranked search,
// and a quiet footer naming the picked emoji. Tab / Shift+Tab jumps categories,
// arrows / Ctrl+HJKL move cells, Enter or click types and copies.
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
		var text = String(raw || "").trim();
		if (text === "")
			return "";
		var flagMatch = /flag:\s*([^_]+?)(?:\s+[a-z]+_[a-z_]+|$)/i.exec(text);
		if (flagMatch) {
			var parts = [];
			var seenFlag = {};
			for (const w of flagMatch[1].trim().split(/\s+/)) {
				var lw = w.toLowerCase();
				if (!w || seenFlag[lw])
					continue;
				seenFlag[lw] = true;
				parts.push(w === "&" ? "&" : w.charAt(0).toUpperCase() + w.slice(1));
			}
			return "Flag: " + parts.join(" ");
		}
		var tokens = text.split(/\s+/);
		var plain = tokens.filter(t => !t.includes("_"));
		var source = plain.length > 0 ? plain : text.replace(/_/g, " ").split(/\s+/);
		var seen = {};
		var words = [];
		for (const w of source) {
			var key = w.toLowerCase();
			if (!w || seen[key])
				continue;
			seen[key] = true;
			words.push(w);
			if (words.length >= 5)
				break;
		}
		var stop = ["with", "of", "on", "in", "the", "a", "an", "and", "for", "to"];
		while (words.length > 2 && stop.includes(words[words.length - 1].toLowerCase()))
			words.pop();
		var out = words.join(" ");
		return out === "" ? "" : out.charAt(0).toUpperCase() + out.slice(1);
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
	readonly property int cellTarget: 76
	readonly property int cellHeight: 70
	readonly property int headingHeight: Theme.fontSizeTiny + 14
	readonly property int tabBarHeight: Theme.controlHeight
	readonly property int footerHeight: Theme.controlHeightSmall + 10
	readonly property int columns: Math.max(1, Math.floor((width - 12) / cellTarget))

	// Precomputed once per emoji table / column width change.
	readonly property var browseCategoryRows: {
		if (emojis.length === 0)
			return [];
		var cols = pane.columns;
		var byGroup = {};
		for (var it of emojis) {
			if (!it?.e || !it.g)
				continue;
			if (!byGroup[it.g])
				byGroup[it.g] = [];
			byGroup[it.g].push(it);
		}
		var out = [];
		for (var c of allCategories) {
			if (c.key === "recent")
				continue;
			var items = byGroup[c.key];
			if (items && items.length > 0)
				out = out.concat(chunk(items, cols, c.key, c.heading));
		}
		return out;
	}

	readonly property var recentEmojis: {
		if (!pane.visible || emojis.length === 0)
			return [];
		var scored = [];
		for (var it of emojis) {
			if (!it?.e)
				continue;
			var u = Prefs.usageScore("emoji:" + it.e);
			if (u > 0)
				scored.push({ item: it, u: u });
		}
		scored.sort((a, b) => b.u - a.u);
		return scored.slice(0, columns).map(x => x.item);
	}

	readonly property var categories: allCategories.filter(c => c.key !== "recent" || recentEmojis.length > 0)

	readonly property var searchResult: {
		if (!pane.visible || emojis.length === 0 || needle === "")
			return { rows: [], total: 0 };
		var scored = [];
		for (var i = 0; i < emojis.length; i++) {
			var it = emojis[i];
			if (!it?.e)
				continue;
			var hay = String(it.k || "");
			var score = Search.emojiScore(hay, needle);
			if (score === -1)
				continue;
			scored.push({ item: it, score: score, usage: Prefs.usageScore("emoji:" + it.e), len: hay.length, order: i });
		}
		scored.sort((a, b) => a.score - b.score || b.usage - a.usage || a.order - b.order || a.len - b.len);
		return { rows: chunk(scored.map(x => x.item), pane.columns, "matches", ""), total: scored.length };
	}

	readonly property var rows: {
		if (!pane.visible || emojis.length === 0)
			return [];
		if (!browsing)
			return searchResult.rows;
		var recent = recentEmojis.length > 0 ? chunk(recentEmojis, pane.columns, "recent", "Recent") : [];
		return recent.concat(browseCategoryRows);
	}

	readonly property int rowsHeight: rows.reduce((h, r) => h + cellHeight + (r.heading !== "" ? headingHeight : 0), 0)
	readonly property var currentRow: rows[list.currentIndex] ?? null
	readonly property var current: currentRow ? (currentRow.cells[Math.min(colIndex, currentRow.cells.length - 1)] ?? null) : null

	// Live scroll-spy: follows the picked row while it is on screen, otherwise the top visible category.
	property string jumpingGroup: ""
	property bool scrolledAwayByPointer: false
	readonly property string activeGroup: {
		if (!browsing || rows.length === 0)
			return "";
		if (jumpingGroup !== "" && list.gliding)
			return jumpingGroup;
		var y = list.contentY;
		var cur = list.currentItem;
		if (cur && cur.y + cur.height / 2 > y && cur.y + cur.height / 2 < y + list.height)
			return currentRow?.group ?? categories[0]?.key ?? "";
		var topIdx = list.indexAt(10, y + pane.headingHeight + 6);
		if (topIdx >= 0 && topIdx < rows.length)
			return rows[topIdx].group;
		return currentRow?.group ?? categories[0]?.key ?? "";
	}
	readonly property string activeHeading: (allCategories.find(c => c.key === activeGroup)?.heading) ?? ""

	icon: "smile"
	placeholder: "Search emoji…"
	hint: ""
	grid: true
	preferredHeight: browsing ? Theme.listHeight
		: rows.length === 0 ? 120
		: Math.min(Theme.listHeight, rowsHeight + footerHeight + 6)

	function currentVisible(): bool {
		var cur = list.currentItem;
		return cur !== null && cur.y + cur.height / 2 > list.contentY && cur.y + cur.height / 2 < list.contentY + list.height;
	}

	function visibleRowIndex(): int {
		var idx = list.indexAt(10, list.contentY + pane.headingHeight + 6);
		if (idx >= 0 && idx < rows.length)
			return idx;
		return Math.max(0, Math.min(rows.length - 1, list.currentIndex));
	}

	function step(delta: int, repeat: bool): void {
		if (rows.length === 0)
			return;
		if (scrolledAwayByPointer && !currentVisible()) {
			scrolledAwayByPointer = false;
			list.currentIndex = visibleRowIndex();
			return;
		}
		scrolledAwayByPointer = false;
		list.currentIndex = ListNav.wrap(list.currentIndex, delta, rows.length, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
		if (rows.length === 0)
			return;
		if (scrolledAwayByPointer && !currentVisible()) {
			scrolledAwayByPointer = false;
			list.currentIndex = visibleRowIndex();
			colIndex = 0;
			return;
		}
		scrolledAwayByPointer = false;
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
		scrolledAwayByPointer = false;
		jumpingGroup = key;
		list.glideTo(idx, Theme.animNormal);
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
		scrolledAwayByPointer = false;
		if (list.count > 0)
			list.jumpTo(0);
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
		}
	}
	Component.onCompleted: rowsChanged()

	onQueryChanged: {
		colIndex = 0;
		scrolledAwayByPointer = false;
		if (list.count > 0)
			list.jumpTo(0);
	}

	FileView {
		path: Quickshell.shellDir + "/emojis.json"
		blockLoading: true
		onLoaded: {
			try {
				pane.emojis = JSON.parse(text());
			} catch (e) {
				pane.emojis = [];
			}
		}
	}

	// Category pill tabs while browsing; collapsed while searching so results sit right below search.
	Item {
		id: tabBar
		readonly property bool shown: pane.browsing && pane.rows.length > 0
		anchors {
			top: parent.top
			left: parent.left
			right: parent.right
		}
		height: shown ? pane.tabBarHeight + 4 : 0
		opacity: shown ? 1 : 0
		visible: height > 0
		clip: true

		Behavior on height { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
		Behavior on opacity { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }

		RowLayout {
			anchors {
				left: parent.left
				right: parent.right
				verticalCenter: parent.verticalCenter
			}
			spacing: 4

			Repeater {
				model: pane.categories

				delegate: Rectangle {
					id: catTab
					required property var modelData
					readonly property bool active: pane.activeGroup === modelData.key

					Layout.fillWidth: true
					Layout.preferredHeight: pane.tabBarHeight - 2
					radius: Theme.roundingSubtle
					color: active ? Theme.tint(Theme.accentBlue) : catArea.containsMouse ? Theme.hoverBg : "transparent"
					border.color: active ? Theme.tintBorder(Theme.accentBlue) : "transparent"
					border.width: Theme.hairline

					Behavior on color { ColorAnimation { duration: Theme.animFast } }
					Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

					StyledText {
						anchors {
							fill: parent
							leftMargin: 6
							rightMargin: 6
						}
						horizontalAlignment: Text.AlignHCenter
						verticalAlignment: Text.AlignVCenter
						text: catTab.modelData.label
						font.pixelSize: Theme.fontSizeSmall
						font.bold: catTab.active
						color: catTab.active ? Theme.accentBlue : catArea.containsMouse ? Theme.textMain : Theme.textDim
						elide: Text.ElideRight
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
	}

	SelectList {
		id: list
		anchors {
			top: tabBar.bottom
			topMargin: tabBar.visible ? 6 : 0
			left: parent.left
			right: parent.right
			bottom: footerBar.top
			bottomMargin: footerBar.visible ? 4 : 0
		}
		wrap: true
		onGlidingChanged: {
			if (!gliding)
				pane.jumpingGroup = "";
		}
		onPointerScrollingChanged: {
			if (pointerScrolling)
				pane.scrolledAwayByPointer = true;
		}
		// Stable slot model so typing never destroys and recreates emoji rows.
		model: ListModel {
			id: slots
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

			// Integer Repeater model keeps cell delegates alive across searches (zero churn).
			Row {
				y: emojiRow.topInset

				Repeater {
					model: pane.columns

					delegate: Item {
						id: cell
						required property int index
						readonly property var item: emojiRow.rowData.cells[index] ?? null

						width: emojiRow.cellWidth
						height: pane.cellHeight
						visible: item !== null

						HoverSelect {
							enabled: cell.item !== null && !list.dragging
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
							enabled: cell.item !== null
							cursorShape: Qt.PointingHandCursor
							onPressed: cellPress.restart()
							onClicked: {
								list.currentIndex = emojiRow.index;
								pane.colIndex = cell.index;
								if (cell.item?.e)
									pane.pick(cell.item.e);
							}
						}

						Text {
							id: glyph
							anchors.centerIn: parent
							text: cell.item?.e ?? ""
							font.pixelSize: 44
						}
					}
				}
			}
		}
	}

	// Quiet bottom readout: picked emoji & clean name on the left, category or match count on the right.
	Item {
		id: footerBar
		anchors {
			left: parent.left
			right: parent.right
			bottom: parent.bottom
		}
		height: pane.rows.length > 0 ? pane.footerHeight : 0
		visible: height > 0

		Rectangle {
			anchors {
				top: parent.top
				left: parent.left
				right: parent.right
			}
			height: 1
			color: Theme.tileBorder
		}

		RowLayout {
			anchors {
				fill: parent
				topMargin: 4
				leftMargin: 6
				rightMargin: 6
			}
			spacing: 8

			Text {
				visible: !!pane.current
				text: pane.current?.e ?? ""
				font.pixelSize: 22
			}

			StyledText {
				Layout.fillWidth: true
				text: pane.current ? pane.caption(pane.current.k) : ""
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textMain
				elide: Text.ElideRight
			}

			StyledText {
				visible: !pane.browsing || pane.activeHeading !== ""
				text: !pane.browsing
					? (pane.searchResult.total === 1 ? "1 match" : pane.searchResult.total + " matches")
					: pane.activeHeading
				tabular: !pane.browsing
				font.pixelSize: Theme.fontSizeTiny
				color: Theme.textMuted
			}
		}
	}

	EmptyState {
		visible: pane.rows.length === 0
		anchors.centerIn: list
		icon: pane.emojis.length === 0 ? "smile" : "search"
		text: pane.emojis.length === 0 ? "Loading emojis…" : "Nothing matches"
	}
}
