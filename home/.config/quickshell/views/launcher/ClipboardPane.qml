import "../.."
import "../../widgets"
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Controls

// The clipboard history (cliphist), newest first: a card an entry, showing what it holds,
// the first lines of a text or the image itself. Tab opens the picked one whole, in place
// of the list; Enter pastes it, the card's X or Delete deletes it, Clear all under the list, at the right.
// Ctrl+E or Edit types into an open text; Esc, Ctrl+S or leaving it saves it in place of the old one.
LauncherPane {
	id: pane

	property var entries: []
	property bool failed: false
	// The list is in, its first cards' contents with it: nothing jumps once shown.
	property bool loaded: false
	// The cards' contents by id: { text, lines, chars } for a text, { image: true } once
	// the image is in thumbDir.
	property var snippets: ({})
	// The picked entry whole, in place of the list.
	property bool expanded: false

	icon: "clipboard"
	view: list
	placeholder: editing ? "Ctrl+Enter: paste · Esc: save"
		: expanded ? "Enter: paste · Ctrl+E: edit · Esc: back"
		: "Search the clipboard…"
	canGoBack: expanded
	editable: !expanded
	preferredHeight: Theme.listHeight * 2

	readonly property var items: entries.filter(e => e.preview.toLowerCase().includes(query.trim().toLowerCase()))
	readonly property alias count: list.count
	readonly property var current: items[list.currentIndex] ?? null
	readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR")
	readonly property string previewPath: runtimeDir + "/clipboard-preview"
	readonly property string thumbDir: runtimeDir + "/clipboard-cards"
	readonly property alias wipeArmed: wipeConfirm.armed

	// What `current` holds whole, once decoded into previewPath: the image shown
	// from there, the text read back. Only while expanded.
	property string decodedId: ""
	property string decodedText: ""
	// Typing into the open text; wantEdit waits for its decode.
	readonly property bool editing: wholeText.activeFocus
	property bool wantEdit: false
	// After a save, the list reloaded opens the saved entry, the newest.
	property bool openNewest: false
	// Typed into, by the user: the open entry's text as shown is not always byte for byte.
	property bool edited: false

	// cliphist lists an image as "[[ binary data 12 KiB png 640x480 ]]":
	// [size, unit, format, dimensions], or null for text.
	function imageInfo(preview: string): var {
		var m = preview.match(/binary data (\d+(?:\.\d+)?) ([KMG]?i?B) (png|jpe?g|webp|gif|bmp) (\d+x\d+)/);
		return m ? m.slice(1) : null;
	}

	// A text as a card shows it: tabs as spaces, no blank lines around it.
	function tidy(text: string): string {
		return text.replace(/\t/g, "    ").replace(/^\s*\n/, "").replace(/\s+$/, "");
	}

	function link(text: string): string {
		var m = text.trim().match(/^https?:\/\/([^\/\s]+)\S*$/);
		return m ? m[1].replace(/^www\./, "") : "";
	}

	// The card's small line: what it is, how big.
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

	property bool listPending: false
	property var insertQueue: []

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

	// The window shut, or another list took its place: the decoded files go (the texts'
	// first lines stay), and the next time starts at the newest entry, the list.
	function closed(): void {
		saveEdited();
		wipeConfirm.reset();
		decoder.running = false;
		snipper.running = false;
		snipper.wanted = [];
		snipper.batch = [];
		snipper.then = null;
		decodedId = "";
		wantEdit = false;
		expanded = false;
		list.currentIndex = 0;
		var texts = {};
		for (const id in snippets)
			if (!snippets[id].image)
				texts[id] = snippets[id];
		snippets = texts;
		Quickshell.execDetached(["rm", "-rf", previewPath, thumbDir]);
	}

	// Tab: the picked entry whole, or back to the list.
	function tab(delta: int, repeat: bool): void {
		if (!repeat && current)
			expanded = !expanded;
	}

	function back(): bool {
		if (!expanded)
			return false;
		wantEdit = false;
		expanded = false;
		return true;
	}

	function activate(): void {
		if (expanded && edited)
			pasteEdited();
		else
			list.activate();
	}

	function editValue(): void {
		if (!current || imageInfo(current.preview))
			return;
		expanded = true;
		wantEdit = true;
		startEdit();
	}

	function startEdit(): void {
		if (!wantEdit || !whole.decoded)
			return;
		wantEdit = false;
		wholeText.forceActiveFocus();
		wholeText.cursorPosition = wholeText.length;
	}

	function stopEdit(): void {
		saveEdited();
		if (editing)
			queryRequested(query);
	}

	// The edited text in the history in place of the old one, as the newest.
	function saveEdited(): void {
		if (!edited || saver.running || !current)
			return;
		edited = false;
		saver.send([Commands.bin + "clipboard", "replace", current.id], wholeText.text);
		decodedText = wholeText.text;
	}

	// The text as edited, on clipboard-insert's stdin; its copy stores it, the old one goes.
	function pasteEdited(): void {
		if (!current)
			return;
		Quickshell.execDetached([Commands.bin + "clipboard", "delete", current.id]);
		edited = false;
		decodedText = wholeText.text;
		Panels.close("launcher");
		if (inserter.running)
			insertQueue.push(wholeText.text);
		else
			inserter.send([Commands.bin + "clipboard", "insert", "-"], wholeText.text);
	}

	function removeValue(): void {
		if (current)
			remove(current);
	}

	// Drops one entry; the card the keyboard is on stays.
	function remove(entry: var): void {
		Quickshell.execDetached([Commands.bin + "clipboard", "delete", entry.id]);
		var keep = list.currentIndex;
		entries = entries.filter(e => e.id !== entry.id);
		list.currentIndex = Math.min(keep, list.count - 1);
		if (list.count === 0)
			expanded = false;
	}

	// The first click arms it, the second wipes the history.
	function wipe(): void {
		if (!wipeConfirm.ask("wipe", true))
			return;
		Quickshell.execDetached(["cliphist", "wipe"]);
		entries = [];
		expanded = false;
	}

	onQueryChanged: list.currentIndex = 0
	// Another entry under the edit (the edited one deleted): the edit goes with it.
	onCurrentChanged: {
		edited = false;
		if (editing)
			queryRequested(query);
		Qt.callLater(decoder.decode);
	}
	onExpandedChanged: {
		if (!expanded)
			stopEdit();
		Qt.callLater(decoder.decode);
	}
	onDecodedIdChanged: Qt.callLater(startEdit)

	component StdinProc: Process {
		property string payload: ""
		stdinEnabled: true
		function send(cmd: var, text: string): void {
			payload = text;
			command = cmd;
			running = true;
		}
		onStarted: {
			write(payload);
			payload = "";
			stdinEnabled = false;
		}
		onExited: stdinEnabled = true
	}

	StdinProc {
		id: inserter
		onExited: {
			if (pane.insertQueue.length > 0) {
				var next = pane.insertQueue.shift();
				Qt.callLater(() => send([Commands.bin + "clipboard", "insert", "-"], next));
			}
		}
	}

	StdinProc {
		id: saver
		onExited: {
			if (!pane.visible)
				return;
			pane.openNewest = true;
			pane.refreshList();
		}
	}

	Confirm {
		id: wipeConfirm
	}

	// Nothing copied yet is no failure: cliphist has no database until the first copy.
	// The first cards' contents come before the list shows them, so no card grows in sight.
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
		stderr: StdioCollector {
			id: listErr
		}
		stdout: StdioCollector {
			onStreamFinished: {
				var all = this.text.split("\n").filter(l => l.includes("\t")).map(l => {
					var tab = l.indexOf("\t");
					return { id: l.substring(0, tab), preview: l.substring(tab + 1) };
				});
				snipper.then = () => {
					pane.entries = all;
					pane.loaded = true;
					if (pane.openNewest) {
						pane.openNewest = false;
						var i = all.length > 0 ? pane.items.findIndex(e => e.id === all[0].id) : -1;
						if (i < 0)
							pane.expanded = false;
						else
							list.currentIndex = i;
					}
				};
				all.slice(0, 12).forEach(e => pane.want(e));
				if (!snipper.running && snipper.wanted.length === 0)
					snipper.then();
			}
		}
	}

	// A card's contents, asked once it is made.
	function want(entry: var): void {
		if (snippets[entry.id] !== undefined
			|| snipper.wanted.some(w => w.id === entry.id)
			|| snipper.batch.some(w => w.id === entry.id))
			return;
		snipper.wanted = snipper.wanted.concat([entry]);
		Qt.callLater(snipper.next);
	}

	// The cards' contents, a batch at a time: a text's first 1200 bytes with its line and
	// character counts, an image into thumbDir.
	Process {
		id: snipper

		property var wanted: []
		property var batch: []
		// Run once the batch in hand is in (the list waiting for its first cards).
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

		stdout: StdioCollector {
			id: snipOut
		}
	}

	// One decode at a time, of the picked entry while it is open whole; images go to
	// previewPath and load off the GUI thread. Not a FileView: its text() after reload() is stale.
	Process {
		id: decoder

		property string entryId: ""
		property bool image: false

		function decode(): void {
			var e = pane.current;
			if (running || !pane.visible || !pane.expanded || !e || e.id === pane.decodedId)
				return;
			entryId = e.id;
			image = pane.imageInfo(e.preview) !== null;
			command = image ? [Commands.bin + "clipboard", "decode", e.id, pane.previewPath] : ["cliphist", "decode", e.id];
			running = true;
		}

		onExited: code => {
			if (code === 0 && entryId === pane.current?.id) {
				pane.decodedText = image ? "" : decodedOut.text;
				pane.decodedId = entryId;
			}
			Qt.callLater(decode);
		}

		stdout: StdioCollector {
			id: decodedOut
		}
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
		opacity: pane.expanded ? 0 : 1
		visible: opacity > 0
		cacheBuffer: 600

		Behavior on opacity {
			NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
		}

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

			// A row as the launcher's other lists have: no card of its own, the selection marks it.
			height: body.height + 24

			Component.onCompleted: pane.want(modelData)

			Column {
				id: body
				x: 14
				y: 12
				width: parent.width - 28
				spacing: 8

				// The text as it was copied, its first lines; clear of the corner's buttons
				// whether they show or not, so a card keeps its height under the pointer.
				StyledText {
					visible: !card.image
					width: parent.width - tools.width
					text: card.snip ? pane.tidy(card.snip.text) : card.modelData.preview
					textFormat: Text.PlainText
					wrapMode: Text.WrapAtWordBoundaryOrAnywhere
					maximumLineCount: 4
					elide: Text.ElideRight
					mono: true
					font.pixelSize: Theme.fontSizeSmall
				}

				// The image itself, small.
				Rectangle {
					readonly property var size: card.image ? card.image[3].split("x").map(Number) : [1, 1]
					visible: card.image !== null
					height: 104
					width: Math.min(parent.width - tools.width, height * size[0] / Math.max(1, size[1]))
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

			// In the corner, as on a notification: the whole entry, and away with it.
			Row {
				id: tools
				anchors.top: parent.top
				anchors.right: parent.right
				anchors.margins: 6
				spacing: 2
				opacity: card.hovered || card.selected ? 1 : 0
				visible: opacity > 0

				IconButton {
					icon: "maximize-2"
					iconSize: 14
					outlined: false
					implicitWidth: Theme.controlHeightSmall
					implicitHeight: Theme.controlHeightSmall
					onClicked: {
						card.view.currentIndex = card.index;
						pane.expanded = true;
					}
				}

				IconButton {
					icon: "x"
					iconSize: 14
					outlined: false
					danger: true
					implicitWidth: Theme.controlHeightSmall
					implicitHeight: Theme.controlHeightSmall
					onClicked: pane.remove(card.modelData)
				}
			}
		}
	}

	// The whole history, on a second click.
	Item {
		id: clearBar
		anchors.left: parent.left
		anchors.right: parent.right
		anchors.bottom: parent.bottom
		height: pane.entries.length > 0 && !pane.expanded ? 34 : 0
		visible: height > 0

		// At the right, as the notifications' Clear all.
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

	// The picked entry whole, where the list was: Tab, Esc or its X go back, Up and Down
	// go through the others as they are.
	Rectangle {
		id: whole
		readonly property bool decoded: pane.current !== null && pane.decodedId === pane.current.id
		readonly property bool isImage: pane.current !== null && pane.imageInfo(pane.current.preview) !== null
		readonly property var snip: pane.current ? pane.snippets[pane.current.id] ?? null : null
		// Kept out of TextEdit.text: an edit in Qt breaks a declarative binding on TextEdit forever.
		readonly property string displayText: !pane.current ? "" : decoded ? pane.decodedText : snip?.text ?? pane.current.preview
		onDisplayTextChanged: {
			if (!wholeText.activeFocus) {
				wholeText.text = displayText;
				wholeFlick.contentY = 0;
			}
		}

		anchors.fill: parent
		color: Theme.raised
		border.color: Theme.tileBorder
		border.width: Theme.hairline
		radius: Theme.roundingElement
		clip: true
		opacity: pane.expanded && pane.current ? 1 : 0
		scale: pane.expanded ? 1 : 0.98
		visible: opacity > 0

		Behavior on opacity {
			NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
		}
		Behavior on scale {
			NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic }
		}

		Row {
			id: head
			x: 16
			y: 12
			spacing: 8

			LineIcon {
				anchors.verticalCenter: parent.verticalCenter
				name: pane.current ? pane.kindIcon(pane.current, whole.snip) : "text"
				size: 15
				color: Theme.accentBlue
			}

			StyledText {
				anchors.verticalCenter: parent.verticalCenter
				text: !pane.current ? "" : [pane.meta(pane.current, whole.snip), pane.count > 1 ? (list.currentIndex + 1) + " of " + pane.count : ""].filter(t => t !== "").join(" · ")
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textDim
			}
		}

		Row {
			anchors.top: parent.top
			anchors.right: parent.right
			anchors.margins: 8
			spacing: 6

			TextButton {
				visible: !whole.isImage
				implicitHeight: Theme.controlHeightSmall
				icon: "pencil"
				text: "Edit"
				onClicked: pane.editValue()
			}

			TextButton {
				primary: true
				implicitHeight: Theme.controlHeightSmall
				text: pane.edited ? "Paste edited" : "Paste"
				onClicked: pane.activate()
			}

			IconButton {
				icon: "trash"
				iconSize: 14
				outlined: false
				danger: true
				implicitWidth: Theme.controlHeightSmall
				implicitHeight: Theme.controlHeightSmall
				onClicked: {
					if (pane.current)
						pane.remove(pane.current);
				}
			}

			IconButton {
				icon: "x"
				iconSize: 14
				outlined: false
				implicitWidth: Theme.controlHeightSmall
				implicitHeight: Theme.controlHeightSmall
				onClicked: pane.expanded = false
			}
		}

		Image {
			anchors.fill: parent
			anchors.margins: 16
			anchors.topMargin: 48
			visible: whole.isImage && whole.decoded
			source: visible ? "file://" + pane.previewPath : ""
			fillMode: Image.PreserveAspectFit
			// Decoded no larger than shown: a screenshot is a big texture.
			sourceSize.width: width
			sourceSize.height: height
			asynchronous: true
			cache: false
			mipmap: true
		}

		Flickable {
			id: wholeFlick
			anchors.fill: parent
			anchors.margins: 16
			anchors.topMargin: 48
			visible: !whole.isImage
			contentWidth: width
			contentHeight: wholeText.implicitHeight
			clip: true
			flickableDirection: Flickable.VerticalFlick

			ScrollBar.vertical: ThinScrollBar {}

			WheelScroll {
				flickable: wholeFlick
			}

			TextEdit {
				id: wholeText
				width: wholeFlick.width - (wholeFlick.ScrollBar.vertical.visible ? 10 : 0)
				readOnly: !whole.decoded || whole.isImage
				selectByMouse: true
				// Tabs kept as they are, for a paste of the edited text.
				tabStopDistance: metrics.advanceWidth("    ")
				wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
				textFormat: TextEdit.PlainText
				Component.onCompleted: text = whole.displayText
				onTextChanged: {
					if (activeFocus)
						pane.edited = true;
				}
				font.family: Theme.fontMono
				font.pixelSize: Theme.fontSizeSmall
				color: Theme.textMain
				selectionColor: Theme.accentBlue
				selectedTextColor: Theme.bgMain
				renderType: Text.NativeRendering

				Keys.onPressed: event => {
					if (event.key === Qt.Key_Escape)
						pane.stopEdit();
					else if (event.key === Qt.Key_S && event.modifiers & Qt.ControlModifier)
						pane.saveEdited();
					else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && event.modifiers & Qt.ControlModifier)
						pane.activate();
					else
						return;
					event.accepted = true;
				}

				FontMetrics {
					id: metrics
					font: wholeText.font
				}
			}
		}
	}
}
