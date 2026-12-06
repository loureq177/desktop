import "../.."
import "../../widgets"
import Quickshell
import Quickshell.Io
import QtQuick

// Clipboard history (cliphist), newest first: multi-line text snippets or image
// thumbnails. Enter pastes, Delete or X removes one entry, Clear all wipes history.
LauncherPane {
	id: pane

	property var entries: []
	property bool failed: false
	property bool loaded: false
	property var snippets: ({})
	property bool listPending: false

	icon: "clipboard"
	view: list
	placeholder: "Search the clipboard…"
	preferredHeight: Theme.listHeight * 2

	readonly property var items: entries.filter(e => e.preview.toLowerCase().includes(query.trim().toLowerCase()))
	readonly property var current: items[list.currentIndex] ?? null
	readonly property string thumbDir: Quickshell.env("XDG_RUNTIME_DIR") + "/clipboard-cards"
	readonly property alias wipeArmed: wipeConfirm.armed

	function imageInfo(preview: string): var {
		var m = preview.match(/binary data (\d+(?:\.\d+)?) ([KMG]?i?B) (png|jpe?g|webp|gif|bmp) (\d+x\d+)/);
		return m ? m.slice(1) : null;
	}

	function tidy(text: string): string {
		return text.replace(/\t/g, "    ").replace(/^\s*\n/, "").replace(/\s+$/, "");
	}

	function link(text: string): string {
		var m = text.trim().match(/^https?:\/\/([^\/\s]+)\S*$/);
		return m ? m[1].replace(/^www\./, "") : "";
	}

	function meta(entry: var, snip: var): string {
		var img = imageInfo(entry.preview);
		if (img)
			return img[2].toUpperCase() + " · " + img[3].replace("x", "×") + " · " + img[0] + " " + img[1];
		if (!snip)
			return "";
		var host = link(snip.text);
		if (host !== "")
			return "Link · " + host;
		if (snip.lines > 1)
			return snip.lines + " lines · " + snip.chars + " characters";
		return snip.chars === 1 ? "1 character" : snip.chars + " characters";
	}

	function kindIcon(entry: var, snip: var): string {
		if (imageInfo(entry.preview))
			return "image";
		return snip && link(snip.text) !== "" ? "globe" : "text";
	}

	function refreshList(): void {
		if (listProc.running)
			listPending = true;
		else
			listProc.running = true;
	}

	function opened(): void {
		failed = false;
		refreshList();
	}

	function closed(): void {
		wipeConfirm.reset();
		snipper.running = false;
		snipper.wanted = [];
		snipper.batch = [];
		snipper.then = null;
		list.currentIndex = 0;
		var texts = {};
		for (const id in snippets)
			if (!snippets[id].image)
				texts[id] = snippets[id];
		snippets = texts;
		Quickshell.execDetached(["rm", "-rf", thumbDir]);
	}

	function removeValue(): void {
		if (current)
			remove(current);
	}

	function remove(entry: var): void {
		Quickshell.execDetached([Commands.bin + "clipboard", "delete", entry.id]);
		var keep = list.currentIndex;
		entries = entries.filter(e => e.id !== entry.id);
		list.currentIndex = Math.min(keep, list.count - 1);
	}

	function wipe(): void {
		if (!wipeConfirm.ask("wipe", true))
			return;
		Quickshell.execDetached(["cliphist", "wipe"]);
		entries = [];
	}

	function want(entry: var): void {
		if (snippets[entry.id] !== undefined
			|| snipper.wanted.some(w => w.id === entry.id)
			|| snipper.batch.some(w => w.id === entry.id))
			return;
		snipper.wanted = snipper.wanted.concat([entry]);
		Qt.callLater(snipper.next);
	}

	onQueryChanged: list.currentIndex = 0

	Confirm {
		id: wipeConfirm
	}

	Process {
		id: listProc
		command: ["cliphist", "list"]
		onExited: code => {
			pane.failed = code !== 0 && !listErr.text.includes("store something first");
			if (pane.listPending) {
				pane.listPending = false;
				Qt.callLater(pane.refreshList);
			}
		}
		stderr: StdioCollector { id: listErr }
		stdout: StdioCollector {
			onStreamFinished: {
				var all = this.text.split("\n").filter(l => l.includes("\t")).map(l => {
					var tab = l.indexOf("\t");
					return { id: l.substring(0, tab), preview: l.substring(tab + 1) };
				});
				snipper.then = () => {
					pane.entries = all;
					pane.loaded = true;
				};
				all.slice(0, 12).forEach(e => pane.want(e));
				if (!snipper.running && snipper.wanted.length === 0)
					snipper.then();
			}
		}
	}

	Process {
		id: snipper
		property var wanted: []
		property var batch: []
		property var then: null

		function next(): void {
			if (running || wanted.length === 0)
				return;
			batch = wanted.slice(0, 16);
			wanted = wanted.slice(16);
			command = [Commands.bin + "clipboard", "snippets", pane.thumbDir]
				.concat(batch.map(e => (pane.imageInfo(e.preview) ? "i" : "") + e.id));
			running = true;
		}

		onExited: {
			var parsed = {};
			try {
				parsed = JSON.parse(snipOut.text);
			} catch (e) {}
			var got = Object.assign({}, pane.snippets, parsed);
			for (const e of batch)
				if (got[e.id] === undefined)
					got[e.id] = { text: "", lines: 0, chars: 0 };
			pane.snippets = got;
			batch = [];
			if (then && wanted.length === 0) {
				const done = then;
				then = null;
				done();
			}
			Qt.callLater(next);
		}

		stdout: StdioCollector { id: snipOut }
	}

	SelectList {
		id: list
		anchors.top: parent.top
		anchors.bottom: clearBar.top
		anchors.left: parent.left
		anchors.right: parent.right
		anchors.bottomMargin: 6
		spacing: 6
		wrap: true
		highlightOver: true
		model: pane.loaded ? pane.items : []
		cacheBuffer: 600

		onActivated: index => {
			var entry = pane.items[index];
			if (!entry)
				return;
			var img = pane.imageInfo(entry.preview);
			Panels.close("launcher");
			Quickshell.execDetached([Commands.bin + "clipboard", "insert", entry.id].concat(img ? ["image/" + img[2].toLowerCase().replace("jpg", "jpeg")] : []));
		}

		delegate: ListRow {
			id: card
			required property var modelData
			readonly property var image: pane.imageInfo(modelData.preview)
			readonly property var snip: pane.snippets[modelData.id] ?? null

			height: body.height + 24
			Component.onCompleted: pane.want(modelData)

			Column {
				id: body
				x: 14
				y: 12
				width: parent.width - 28
				spacing: 8

				StyledText {
					visible: !card.image
					width: parent.width - removeBtn.width - 6
					text: card.snip ? pane.tidy(card.snip.text) : card.modelData.preview
					textFormat: Text.PlainText
					wrapMode: Text.WrapAtWordBoundaryOrAnywhere
					maximumLineCount: 4
					elide: Text.ElideRight
					mono: true
					font.pixelSize: Theme.fontSizeSmall
				}

				Rectangle {
					readonly property var size: card.image ? card.image[3].split("x").map(Number) : [1, 1]
					visible: card.image !== null
					height: 104
					width: Math.min(parent.width - removeBtn.width - 6, height * size[0] / Math.max(1, size[1]))
					radius: Theme.roundingSubtle
					color: Theme.glass(Theme.bgCard)
					clip: true

					Image {
						anchors.fill: parent
						source: card.snip?.image ? "file://" + pane.thumbDir + "/" + card.modelData.id : ""
						fillMode: Image.PreserveAspectCrop
						sourceSize.height: parent.height * 2
						asynchronous: true
						cache: false
						smooth: true
					}
				}

				Row {
					spacing: 6

					LineIcon {
						anchors.verticalCenter: parent.verticalCenter
						name: pane.kindIcon(card.modelData, card.snip)
						size: 13
						color: card.selected ? Theme.accentBlue : Theme.textDim
					}

					StyledText {
						anchors.verticalCenter: parent.verticalCenter
						text: pane.meta(card.modelData, card.snip)
						font.pixelSize: Theme.fontSizeTiny
						color: Theme.textDim
					}
				}
			}

			IconButton {
				id: removeBtn
				anchors.top: parent.top
				anchors.right: parent.right
				anchors.margins: 6
				icon: "x"
				iconSize: 14
				outlined: false
				danger: true
				implicitWidth: Theme.controlHeightSmall
				implicitHeight: Theme.controlHeightSmall
				opacity: card.hovered || card.selected ? 1 : 0
				visible: opacity > 0
				onClicked: pane.remove(card.modelData)
			}
		}
	}

	Item {
		id: clearBar
		anchors.left: parent.left
		anchors.right: parent.right
		anchors.bottom: parent.bottom
		height: pane.entries.length > 0 ? 34 : 0
		visible: height > 0

		TextButton {
			anchors.right: parent.right
			anchors.rightMargin: 4
			anchors.bottom: parent.bottom
			icon: pane.wipeArmed ? "triangle-alert" : "list-x"
			text: pane.wipeArmed ? "Click again to clear all" : "Clear all"
			danger: pane.wipeArmed
			onClicked: pane.wipe()
		}
	}

	EmptyState {
		visible: list.count === 0 && (pane.loaded || pane.failed)
		anchors.centerIn: list
		icon: pane.failed ? "circle-x" : pane.entries.length === 0 ? "clipboard" : "search"
		text: pane.failed ? "Couldn't read the clipboard history" : pane.entries.length === 0 ? "Nothing copied yet" : "Nothing matches"
	}
}
