import ".."
import "../widgets"
import "../widgets/Input.js" as ListNav
import "./actionmenu"
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Volume, brightness and the switches of the desktop, with a page of their
// own for sound, Network, Bluetooth, Warm light, Focus and recording.
// Pressing E (or clicking Edit) enters inline live edit mode right on the tile grid.
Drawer {
	id: win

	name: "actions"
	// "main", or a subview ("sound", "network", "bluetooth", "nightlight", "focus", "record").
	property string subView: "main"
	property string prevSubView: "main"
	// Inline live edit mode on the Quick Actions tile grid (mouse drag + keyboard reorder).
	property bool editing: false
	property bool editInAvailable: false
	property int editIndex: 0
	property string dragId: ""

	onEditInAvailableChanged: {
		if (editInAvailable)
			mainFlick.contentY = Math.max(0, mainFlick.contentHeight - mainFlick.height);
		else
			mainFlick.contentY = 0;
	}

	readonly property var pages: ({ main: mainPage, sound: soundPage, network: networkPage, wifi: networkPage, bluetooth: btPage, nightlight: nightPage, focus: focusPage, record: recordPage })
	tall: subView === "sound"
	contentHeight: (pages[subView] ?? mainPage).implicitHeight

	// Available Quick Actions tiles; active subset & order come from Prefs.quickActionIds.
	// Shortcuts avoid H/J/K/L (Vim nav), O (open page), S (sound), D (display), E (edit).
	readonly property var tileCatalog: [
		{
			id: "network", key: "N", title: "Network", page: "network",
			icon: System.wiredUp && !System.wifiUp ? "ethernet-port" : !System.wifi ? "ethernet-port" : !System.wifiUp ? "wifi-off" : System.wifiSignal >= 0 ? System.signalIcon(System.wifiSignal) : "wifi",
			subtitle: System.wiredUp && !System.wifiUp ? "Ethernet" : !System.wifi ? (System.online ? "Ethernet" : "Disconnected") : System.wifiStatus,
			active: System.online || System.wifiOn, tint: Theme.accentBlue,
			toggle: System.wifi ? () => System.toggleWifi() : null
		},
		{
			id: "bluetooth", key: "B", title: "Bluetooth", page: "bluetooth",
			icon: System.btIcon, subtitle: System.btStatus,
			active: System.btEnabled, tint: Theme.accentBlue,
			toggle: () => System.toggleBt()
		},
		{
			id: "nightlight", key: "W", title: "Warm light", page: "nightlight",
			icon: "moon", subtitle: Modes.nightLight ? Modes.nightLightStrength + "%" : "",
			active: Modes.nightLight, tint: Theme.warning,
			toggle: () => Modes.toggleNightLight()
		},
		{
			id: "focus", key: "F", title: "Focus", page: "focus",
			icon: Modes.focus ? "bell-off" : "bell",
			subtitle: Modes.focusUntil > 0 ? "Until " + Modes.clockText(Modes.focusUntil) : !Modes.focus && Modes.sharing ? "Screen shared" : "",
			active: Modes.focus, tint: Theme.warning,
			toggle: () => { Modes.focus = !Modes.focus; }
		},
		{
			id: "awake", key: "A", title: "Keep awake", page: "",
			icon: "coffee", subtitle: Modes.awake ? "Active" : "",
			active: Modes.awake, tint: Theme.accentBlue,
			toggle: () => Commands.run("awake")
		},
		{
			id: "record", key: "R", title: Modes.recording ? "Recording" : "Record", page: "record",
			icon: Modes.recording ? "circle-stop" : "video", subtitle: Modes.recording ? "Active" : "",
			active: Modes.recording, tint: Theme.critical,
			toggle: () => Modes.recording ? Modes.stopRecording() : Modes.startRecording()
		},
		{
			id: "screenshot", key: "P", title: "Screenshot", page: "",
			icon: "camera", subtitle: "",
			active: false, tint: Theme.accentBlue,
			toggle: () => Commands.run("screenshot")
		},
		{
			id: "ocr", key: "T", title: "OCR", page: "",
			icon: "scan-text", subtitle: "",
			active: false, tint: Theme.accentBlue,
			toggle: () => Commands.run("ocr")
		},
		{
			id: "picker", key: "I", title: "Color picker", page: "",
			icon: "pipette", subtitle: "",
			active: false, tint: Theme.accentBlue,
			toggle: () => Commands.run("picker")
		},
		{
			id: "dictation", key: "V", title: "Dictation", page: "",
			icon: "audio-lines", subtitle: Modes.dictation !== "" ? "Listening" : "",
			active: Modes.dictation !== "", tint: Theme.critical,
			toggle: () => Commands.run("dictation")
		},
		{
			id: "debug", key: "G", title: "Debug", page: "",
			icon: "bug", subtitle: Modes.debug ? (Modes.debugCount > 0 ? Modes.debugCount + " logged" : "Watching") : "",
			active: Modes.debug, tint: Modes.debugErrors > 0 ? Theme.critical : Theme.warning,
			toggle: () => Commands.run("debug")
		}
	].concat(Modes.batteryCareSupported ? [{
		id: "batterycare", key: "C", title: "Battery care", page: "",
		icon: "battery-medium", subtitle: Modes.batteryCare ? "Limit active" : "",
		active: Modes.batteryCare, tint: Theme.accentGreen,
		toggle: () => Commands.script("battery-care")
	}] : [], Settings.powerProfiles.length > 1 ? [{
		id: "power", key: "M", title: "Power mode", page: "",
		icon: "gauge", subtitle: Settings.powerProfileLabel,
		active: Settings.powerProfile !== "" && Settings.powerProfile !== "balanced",
		tint: Settings.powerProfile === "performance" ? Theme.warning : Theme.accentGreen,
		toggle: () => Settings.cyclePowerProfile()
	}] : [])

	readonly property var activeTileSpecs: {
		var byId = {};
		for (const item of tileCatalog)
			byId[item.id] = item;
		var chosen = Prefs.quickActionIds.map(id => byId[id]).filter(x => x);
		return chosen.length > 0 ? chosen : tileCatalog.slice(0, 4);
	}
	readonly property var inactiveTileSpecs: {
		var activeSet = {};
		for (const item of activeTileSpecs)
			activeSet[item.id] = true;
		return tileCatalog.filter(item => !activeSet[item.id]);
	}
	readonly property bool hasRecordTile: activeTileSpecs.some(t => t.id === "record")
	readonly property bool hasAwakeTile: activeTileSpecs.some(t => t.id === "awake")
	readonly property int tileHeight: Math.max(70, Theme.fontSize * 3 + 28)

	// The keyboard's place: a slider's row, or a row and column of the tiles.
	property int navRow: 0
	property int navCol: 0
	readonly property var sliders: Brightness.percent >= 0 ? [volRow, briRow] : [volRow]
	readonly property int rowCount: sliders.length + Math.ceil(activeTileSpecs.length / 2)

	function saveQuickActions(ids: var): void {
		if (ids.length === 0)
			return;
		Prefs.set("quickActions", ids.join(","));
	}

	function enterEdit(): void {
		subView = "main";
		editing = true;
		editInAvailable = false;
		editIndex = Math.max(0, Math.min(activeTileSpecs.length - 1, navRow >= sliders.length ? (navRow - sliders.length) * 2 + navCol : 0));
		dragId = "";
		mainPage.forceActiveFocus();
	}

	function exitEdit(): void {
		editing = false;
		dragId = "";
		if (Panels.returnTo) {
			Panels.goBack();
			return;
		}
		mainPage.forceActiveFocus();
	}

	function removeActiveTile(id: string): void {
		var ids = activeTileSpecs.map(t => t.id);
		if (ids.length <= 1)
			return;
		var idx = ids.indexOf(id);
		if (idx < 0)
			return;
		ids.splice(idx, 1);
		saveQuickActions(ids);
		if (!editInAvailable)
			editIndex = Math.max(0, Math.min(ids.length - 1, editIndex));
	}

	function addAvailableTile(id: string): void {
		var ids = activeTileSpecs.map(t => t.id);
		if (ids.includes(id))
			return;
		ids.push(id);
		var remaining = inactiveTileSpecs.length - 1;
		saveQuickActions(ids);
		if (editInAvailable) {
			if (remaining <= 0) {
				editInAvailable = false;
				editIndex = ids.length - 1;
			} else {
				editIndex = Math.max(0, Math.min(remaining - 1, editIndex));
			}
		}
	}

	function insertActiveTile(id: string, toIdx: int): void {
		var ids = activeTileSpecs.map(t => t.id);
		if (ids.includes(id))
			return;
		var clamped = Math.max(0, Math.min(ids.length, toIdx));
		ids.splice(clamped, 0, id);
		saveQuickActions(ids);
	}

	function moveActiveTile(fromIdx: int, toIdx: int): void {
		var ids = activeTileSpecs.map(t => t.id);
		if (fromIdx < 0 || fromIdx >= ids.length)
			return;
		var clamped = Math.max(0, Math.min(ids.length - 1, toIdx));
		if (fromIdx === clamped)
			return;
		var moved = ids.splice(fromIdx, 1)[0];
		ids.splice(clamped, 0, moved);
		saveQuickActions(ids);
	}

	function stepEditGrid(dx: int, dy: int): void {
		var activeLen = activeTileSpecs.length;
		var availLen = inactiveTileSpecs.length;
		var listLen = editInAvailable ? availLen : activeLen;
		if (listLen === 0)
			return;
		if (dx !== 0) {
			var rowStart = Math.floor(editIndex / 2) * 2;
			var rowCols = Math.min(2, listLen - rowStart);
			if (rowCols > 1)
				editIndex = rowStart + (dx > 0 ? 1 : 0);
			return;
		}
		var col = editIndex % 2;
		var next = editIndex + dy * 2;
		if (next >= 0 && next < listLen) {
			editIndex = next;
		} else if (!editInAvailable && dy > 0 && availLen > 0) {
			editInAvailable = true;
			editIndex = Math.min(col, availLen - 1);
		} else if (editInAvailable && dy < 0 && activeLen > 0) {
			editInAvailable = false;
			var lastRowStart = Math.floor((activeLen - 1) / 2) * 2;
			editIndex = Math.min(activeLen - 1, lastRowStart + col);
		} else if (dy > 0 && next >= listLen && editIndex < listLen - 1) {
			editIndex = listLen - 1;
		}
	}

	function tileAt(r: int, c: int): Item {
		if (r < sliders.length)
			return null;
		var i = (r - sliders.length) * 2 + c;
		if (i < 0 || i >= tileRepeater.count)
			return null;
		return tileRepeater.itemAt(i);
	}

	function selectTileIndex(i: int): void {
		if (i < 0)
			return;
		navRow = sliders.length + Math.floor(i / 2);
		navCol = i % 2;
	}

	// Sideways the volume moves by 2%, brightness by 5%, a row of tiles to its other tile.
	function moveSide(delta: int): void {
		if (navRow === 0)
			Audio.step(2 * delta);
		else if (navRow < sliders.length)
			Brightness.setPercent(Brightness.percent + 5 * delta);
		else {
			var rowStart = (navRow - sliders.length) * 2;
			var rowCols = Math.min(2, activeTileSpecs.length - rowStart);
			if (rowCols > 1)
				navCol = delta > 0 ? 1 : 0;
			else
				navCol = 0;
		}
	}

	onShownChanged: {
		if (!shown) {
			editing = false;
			dragId = "";
		}
	}

	onOpened: mode => {
		var wantEdit = mode === "customize" || mode === "edit";
		var next = wantEdit ? "main" : (pages[mode] ? mode : "main");
		prevSubView = next;
		subView = next;
		editing = wantEdit;
		editInAvailable = false;
		editIndex = 0;
		dragId = "";
		pageSwap.stop();
		pageLayer.opacity = 1;
		pageShift.x = 0;
		Brightness.read();
		Modes.readNightLight();
		navRow = 0;
		navCol = 0;
		(pages[subView] ?? mainPage).forceActiveFocus();
	}
	onSubViewChanged: {
		if (Panels.active === "actions")
			Panels.mode = subView === "main" ? (editing ? "customize" : "") : subView;
		if (shown && subView !== prevSubView) {
			pageShiftIn.from = subView === "main" ? -18 : 18;
			pageSwap.restart();
		}
		prevSubView = subView;
		(pages[subView] ?? mainPage).forceActiveFocus();
	}

	ParallelAnimation {
		id: pageSwap
		onRunningChanged: System.boostGpu("actions-page", running)
		NumberAnimation { target: pageLayer; property: "opacity"; from: 0; to: 1; duration: Theme.animFast; easing.type: Easing.OutCubic }
		NumberAnimation { id: pageShiftIn; target: pageShift; property: "x"; from: 18; to: 0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
	}

	// Brightness changed here lifts the dim behind until the row loses focus.
	readonly property bool onBrightness: shown && subView === "main" && !editing && sliders[navRow] === briRow
	onOnBrightnessChanged: Brightness.track("actions", onBrightness)
	Component.onDestruction: {
		Brightness.track("actions", false);
		System.boostGpu("actions-page", false);
	}

	// A reading at the top; with `run`, a switch lit while `active`.
	component Status: Rectangle {
		id: status
		default property alias content: statusRow.data
		property var run: null
		property bool active: false
		property color tone: Theme.accentBlue
		property string key: ""
		property bool ready: false

		implicitWidth: statusRow.implicitWidth + 20 + (key !== "" ? 12 : 0)
		implicitHeight: Theme.controlHeight
		radius: Theme.roundingElement
		color: active ? Theme.tint(tone) : statusArea.containsMouse ? Theme.track : Theme.raised
		border.color: active ? Theme.tintBorder(tone) : Theme.tileBorder
		border.width: Theme.hairline

		Component.onCompleted: ready = true
		onActiveChanged: {
			if (ready && win.shown)
				statusPop.restart();
		}

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		Press {
			id: statusPress
			target: status
			depth: 0.95
		}

		SequentialAnimation {
			id: statusPop
			NumberAnimation { target: status; property: "scale"; to: 1.05; duration: 90; easing.type: Easing.OutCubic }
			NumberAnimation { target: status; property: "scale"; to: 1.0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
		}

		MouseArea {
			id: statusArea
			anchors.fill: parent
			anchors.topMargin: -5
			anchors.bottomMargin: -5
			enabled: status.run !== null
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
			onPressed: statusPress.restart()
			onClicked: status.run()
		}

		HotkeyHint {
			anchors.right: parent.right
			anchors.bottom: parent.bottom
			anchors.rightMargin: 6
			anchors.bottomMargin: 2
			key: status.key
			lit: statusArea.containsMouse
		}

		Row {
			id: statusRow
			x: 10
			anchors.verticalCenter: parent.verticalCenter
			spacing: 7
		}
	}

	// A switch, a page, or both: the badge flips the switch, the rest opens the page.
	component Tile: Rectangle {
		id: tile

		property int tileIndex: -1
		property string tileId: ""
		property string key: ""
		property string title: ""
		property string subtitle: ""
		property string icon: ""
		property bool active: false
		property color tint: Theme.accentBlue
		property string page: ""
		property var toggle: null
		readonly property bool switchable: page !== "" && toggle !== null
		readonly property bool selected: win.editing ? (!win.editInAvailable && win.editIndex === tileIndex) : (win.tileAt(win.navRow, win.navCol) === tile)
		readonly property bool beingDragged: win.editing && win.dragId !== "" && win.dragId === tileId
		readonly property bool badgeHovered: !win.editing && badgeArea.containsMouse
		property bool animReady: false

		function open(): void {
			if (!tilePress.running)
				tilePress.restart();
			if (page !== "")
				win.subView = page;
			else if (toggle)
				toggle();
		}

		function flip(): void {
			if (!tilePress.running)
				tilePress.restart();
			if (toggle)
				toggle();
			else
				open();
		}

		Component.onCompleted: animReady = true
		onActiveChanged: {
			if (!animReady || !win.shown || win.editing)
				return;
			if (active) {
				toggleOffAnim.stop();
				toggleOnAnim.restart();
			} else {
				toggleOnAnim.stop();
				toggleOffAnim.restart();
			}
		}

		Layout.fillWidth: true
		Layout.preferredWidth: 1
		Layout.preferredHeight: win.tileHeight
		radius: Theme.roundingElement
		clip: true
		color: beingDragged ? Theme.alpha(Theme.accentBlue, 0.08) : active ? Theme.tint(tint) : Theme.raised
		border.color: beingDragged ? Theme.accentBlue : win.editing ? (selected ? Theme.accentBlue : Theme.tileBorderHover) : (active ? Theme.tintBorder(tint) : Theme.tileBorder)
		border.width: beingDragged || (win.editing && selected) ? Theme.borderSize : Theme.hairline
		opacity: beingDragged ? 0.35 : 1

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }
		Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

		// Soft tint wave blooming outward from the badge when a tile switches on.
		Rectangle {
			id: toggleWave
			x: 31 - width / 2
			y: tile.height / 2 - height / 2
			width: 96
			height: 96
			radius: 48
			color: tile.tint
			opacity: 0
			scale: 0.35
			visible: opacity > 0.005
		}

		ParallelAnimation {
			id: toggleOnAnim
			SequentialAnimation {
				NumberAnimation { target: badgeRect; property: "scale"; from: 0.86; to: 1.1; duration: 110; easing.type: Easing.OutCubic }
				NumberAnimation { target: badgeRect; property: "scale"; to: 1.0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			}
			SequentialAnimation {
				NumberAnimation { target: tileIcon; property: "scale"; from: 0.78; to: 1.14; duration: 120; easing.type: Easing.OutCubic }
				NumberAnimation { target: tileIcon; property: "scale"; to: 1.0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			}
			NumberAnimation { target: toggleWave; property: "scale"; from: 0.35; to: 2.8; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			NumberAnimation { target: toggleWave; property: "opacity"; from: 0.26; to: 0; duration: Theme.animNormal; easing.type: Easing.OutCubic }
		}

		ParallelAnimation {
			id: toggleOffAnim
			SequentialAnimation {
				NumberAnimation { target: badgeRect; property: "scale"; to: 0.88; duration: 85; easing.type: Easing.OutCubic }
				NumberAnimation { target: badgeRect; property: "scale"; to: 1.0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			}
			SequentialAnimation {
				NumberAnimation { target: tileIcon; property: "scale"; to: 0.86; duration: 85; easing.type: Easing.OutCubic }
				NumberAnimation { target: tileIcon; property: "scale"; to: 1.0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
			}
		}

		ListHighlight {
			selected: tile.selected && !win.editing
		}

		HoverSelect {
			enabled: !win.editing
			onSelected: win.selectTileIndex(tile.tileIndex)
		}

		Press {
			id: tilePress
			target: tile
			depth: 0.97
		}

		MouseArea {
			anchors.fill: parent
			enabled: !win.editing
			cursorShape: Qt.PointingHandCursor
			onPressed: tilePress.restart()
			onClicked: {
				win.selectTileIndex(tile.tileIndex);
				tile.open();
			}
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 10
			anchors.rightMargin: 10
			spacing: 10

			Rectangle {
				id: badgeRect
				Layout.preferredWidth: 42
				Layout.preferredHeight: 42
				radius: Theme.roundingSubtle
				color: tile.active ? (tile.badgeHovered ? Theme.hoverOn(tile.tint) : tile.tint)
					: tile.badgeHovered ? Theme.track : Theme.raisedBg
				border.color: tile.active ? "transparent" : Theme.tileBorderHover
				border.width: Theme.hairline

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				LineIcon {
					id: tileIcon
					anchors.centerIn: parent
					name: tile.icon
					size: 22
					color: tile.active ? Theme.bgMain : tile.badgeHovered || tile.selected ? Theme.textMain : Theme.textDim

					Behavior on color { ColorAnimation { duration: Theme.animFast } }
				}

				MouseArea {
					id: badgeArea
					anchors.fill: parent
					enabled: !win.editing && tile.switchable
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onPressed: tilePress.restart()
					onClicked: {
						win.selectTileIndex(tile.tileIndex);
						tile.flip();
					}
				}
			}

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 2

				StyledText {
					Layout.fillWidth: true
					text: tile.title
					font.bold: true
					elide: Text.ElideRight
				}

				StyledText {
					visible: text !== ""
					Layout.fillWidth: true
					text: tile.subtitle
					tabular: true
					font.pixelSize: Theme.fontSizeSmall
					color: Theme.textDim
					elide: Text.ElideRight
				}
			}

			StyledText {
				visible: !win.editing && tile.page !== ""
				text: "›"
				font.bold: true
				color: tile.selected ? Theme.textMain : Theme.textDim
				transform: Translate {
					x: tile.selected && !win.editing ? 2 : 0
					Behavior on x { NumberAnimation { duration: Theme.animFast; easing.type: Easing.OutCubic } }
				}

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
			}
		}

		// Edit mode remove badge on top-right corner (click handled by dragOverlay so dragging never breaks).
		Rectangle {
			visible: win.editing && win.activeTileSpecs.length > 1 && !tile.beingDragged
			anchors.top: parent.top
			anchors.right: parent.right
			anchors.topMargin: 6
			anchors.rightMargin: 6
			width: 20
			height: 20
			radius: 10
			color: tile.selected ? Theme.tint(Theme.critical) : Theme.raisedBg
			border.color: tile.selected ? Theme.tintBorder(Theme.critical) : Theme.tileBorder
			border.width: Theme.hairline

			LineIcon {
				anchors.centerIn: parent
				name: "x"
				size: 11
				color: tile.selected ? Theme.critical : Theme.textDim
			}
		}

		HotkeyHint {
			visible: !win.editing && tile.key !== ""
			anchors.right: parent.right
			anchors.bottom: parent.bottom
			anchors.rightMargin: 10
			anchors.bottomMargin: 6
			key: tile.key
			lit: tile.selected
		}
	}

	Item {
		id: pageLayer
		anchors.fill: parent
		transform: Translate { id: pageShift }

	FocusScope {
		id: mainPage
		anchors.fill: parent
		implicitHeight: mainCol.implicitHeight
		focus: true
		visible: win.subView === "main"

		onVisibleChanged: {
			if (visible)
				mainFlick.contentY = 0;
		}

		// Normal mode: Enter clicks the tile, Space its badge, O opens its page, E enters live edit.
		// Edit mode: HJKL/Arrows navigate grid + shelf, Shift+HJKL/Arrows reorder live, Space/Enter toggle, R resets, Esc/E done.
		Keys.onPressed: event => {
			var moves = [Qt.Key_H, Qt.Key_J, Qt.Key_K, Qt.Key_L, Qt.Key_Left, Qt.Key_Down, Qt.Key_Up, Qt.Key_Right];
			if (event.isAutoRepeat && !moves.includes(event.key))
				return;

			if (win.editing) {
				var shifted = !!(event.modifiers & Qt.ShiftModifier);
				switch (event.key) {
				case Qt.Key_Escape:
				case Qt.Key_Q:
				case Qt.Key_E:
					win.exitEdit();
					break;
				case Qt.Key_R:
					if (Prefs.changed("quickActions")) {
						Prefs.reset("quickActions");
						win.editInAvailable = false;
						win.editIndex = Math.min(win.editIndex, win.activeTileSpecs.length - 1);
					}
					break;
				case Qt.Key_H:
				case Qt.Key_Left:
					if (shifted && !win.editInAvailable) {
						var prevH = Math.max(0, win.editIndex - 1);
						win.moveActiveTile(win.editIndex, prevH);
						win.editIndex = prevH;
					} else {
						win.stepEditGrid(-1, 0);
					}
					break;
				case Qt.Key_L:
				case Qt.Key_Right:
					if (shifted && !win.editInAvailable) {
						var nextL = Math.min(win.activeTileSpecs.length - 1, win.editIndex + 1);
						win.moveActiveTile(win.editIndex, nextL);
						win.editIndex = nextL;
					} else {
						win.stepEditGrid(1, 0);
					}
					break;
				case Qt.Key_K:
				case Qt.Key_Up:
					if (shifted && !win.editInAvailable) {
						var prevK = Math.max(0, win.editIndex - 2);
						win.moveActiveTile(win.editIndex, prevK);
						win.editIndex = prevK;
					} else if (shifted && win.editInAvailable) {
						var pullSpec = win.inactiveTileSpecs[win.editIndex];
						if (pullSpec) {
							win.addAvailableTile(pullSpec.id);
							win.editInAvailable = false;
							win.editIndex = Math.max(0, win.activeTileSpecs.findIndex(t => t.id === pullSpec.id));
						}
					} else {
						win.stepEditGrid(0, -1);
					}
					break;
				case Qt.Key_J:
				case Qt.Key_Down:
					if (shifted && !win.editInAvailable) {
						var onLastActiveRow = Math.floor(win.editIndex / 2) === Math.floor((win.activeTileSpecs.length - 1) / 2);
						if (onLastActiveRow) {
							var pushSpec = win.activeTileSpecs[win.editIndex];
							if (pushSpec && win.activeTileSpecs.length > 1) {
								win.removeActiveTile(pushSpec.id);
								win.editInAvailable = true;
								win.editIndex = Math.max(0, win.inactiveTileSpecs.findIndex(t => t.id === pushSpec.id));
							}
						} else {
							var nextJ = Math.min(win.activeTileSpecs.length - 1, win.editIndex + 2);
							win.moveActiveTile(win.editIndex, nextJ);
							win.editIndex = nextJ;
						}
					} else {
						win.stepEditGrid(0, 1);
					}
					break;
				case Qt.Key_Return:
				case Qt.Key_Enter:
				case Qt.Key_Space:
					if (win.editInAvailable) {
						var addSpec = win.inactiveTileSpecs[win.editIndex];
						if (addSpec)
							win.addAvailableTile(addSpec.id);
					} else {
						var remSpec = win.activeTileSpecs[win.editIndex];
						if (remSpec)
							win.removeActiveTile(remSpec.id);
					}
					break;
				case Qt.Key_Delete:
				case Qt.Key_Backspace:
					if (!win.editInAvailable) {
						var delSpec = win.activeTileSpecs[win.editIndex];
						if (delSpec)
							win.removeActiveTile(delSpec.id);
					}
					break;
				default:
					return;
				}
				event.accepted = true;
				return;
			}

			var tile = win.tileAt(win.navRow, win.navCol);
			switch (event.key) {
			case Qt.Key_J:
			case Qt.Key_Down:
			case Qt.Key_K:
			case Qt.Key_Up:
				var down = event.key === Qt.Key_J || event.key === Qt.Key_Down;
				win.navRow = Math.max(0, Math.min(win.rowCount - 1, win.navRow + (down ? 1 : -1)));
				break;
			case Qt.Key_H:
			case Qt.Key_Left:
				win.moveSide(-1);
				break;
			case Qt.Key_L:
			case Qt.Key_Right:
				win.moveSide(1);
				break;
			case Qt.Key_Return:
			case Qt.Key_Enter:
			case Qt.Key_Space:
				if (win.navRow === 0)
					event.key === Qt.Key_Space ? Audio.toggleMute() : volRow.pageRequested();
				else if (win.navRow < win.sliders.length) {
					if (event.key !== Qt.Key_Space)
						briRow.pageRequested();
				}
				else if (tile)
					event.key === Qt.Key_Space ? tile.flip() : tile.open();
				break;
			case Qt.Key_O:
				if (win.navRow < win.sliders.length)
					win.sliders[win.navRow].pageRequested();
				else if (tile?.page)
					tile.open();
				break;
			case Qt.Key_E:
				win.enterEdit();
				break;
			default:
				if (event.key === volRow.key.charCodeAt(0)) {
					win.navRow = 0;
					(event.modifiers & Qt.ShiftModifier) ? Audio.toggleMute() : volRow.pageRequested();
					break;
				}
				if (briRow.visible && event.key === briRow.key.charCodeAt(0)) {
					win.navRow = 1;
					briRow.pageRequested();
					break;
				}
				if (awakeChip.visible && event.key === awakeChip.key.charCodeAt(0)) {
					awakeChip.run();
					break;
				}
				if (recordChip.visible && event.key === recordChip.key.charCodeAt(0)) {
					(event.modifiers & Qt.ShiftModifier) ? (Modes.recording ? Modes.stopRecording() : Modes.startRecording()) : recordChip.run();
					break;
				}
				var matchIdx = win.activeTileSpecs.findIndex(s => s.key !== "" && event.key === s.key.charCodeAt(0));
				if (matchIdx < 0)
					return;
				win.selectTileIndex(matchIdx);
				var matchedTile = tileRepeater.itemAt(matchIdx);
				if (matchedTile)
					(event.modifiers & Qt.ShiftModifier) ? matchedTile.flip() : matchedTile.open();
			}
			event.accepted = true;
		}

		// Normal header: memory, optional Record/Keep awake chips, and Edit (E).
		Flickable {
			id: mainFlick
			anchors.fill: parent
			contentWidth: width
			contentHeight: mainCol.implicitHeight
			interactive: contentHeight > height + 1 && win.dragId === ""
			clip: true
			boundsBehavior: Flickable.StopAtBounds
			ScrollBar.vertical: ThinScrollBar {}

			WheelScroll {
				flickable: mainFlick
				visible: mainFlick.interactive
				enabled: mainFlick.interactive
			}

			ColumnLayout {
				id: mainCol
				width: mainFlick.width
				spacing: 10

		RowLayout {
			visible: !win.editing
			Layout.fillWidth: true
			spacing: 8

			Status {
				visible: System.memoryPercent >= 0

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: "memory-stick"
					color: System.memoryPercent >= 90 ? Theme.critical : System.memoryPercent >= 75 ? Theme.warning : Theme.textDim
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: System.memoryPercent + "%"
					tabular: true
					font.pixelSize: Theme.fontSizeSmall
					font.bold: true
				}
			}

			Item {
				Layout.fillWidth: true
			}

			Status {
				id: recordChip
				visible: !win.hasRecordTile
				active: Modes.recording
				tone: Theme.critical
				run: () => { win.subView = "record"; }
				key: "R"

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: Modes.recording ? "circle-stop" : "video"
					color: recordChip.active ? Theme.critical : Theme.textDim
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: Modes.recording ? "Recording" : "Record"
					font.pixelSize: Theme.fontSizeSmall
					font.bold: true
					color: recordChip.active ? Theme.critical : Theme.textMain
				}
			}

			Status {
				id: awakeChip
				visible: !win.hasAwakeTile
				readonly property var cmd: Commands.get("awake")
				active: cmd?.active ?? false
				run: () => cmd?.run()
				key: "A"

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: "coffee"
					color: awakeChip.active ? Theme.accentBlue : Theme.textDim
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: "Keep awake"
					font.pixelSize: Theme.fontSizeSmall
					font.bold: true
				}
			}

			Status {
				run: () => win.enterEdit()
				key: "E"

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: "pencil"
					size: 14
					color: Theme.textDim
				}
			}
		}

		// Inline edit header: title, live keyboard hint, Reset (R), Done (Esc).
		RowLayout {
			visible: win.editing
			Layout.fillWidth: true
			spacing: 8

			ColumnLayout {
				Layout.fillWidth: true
				spacing: 0

				StyledText {
					text: "Edit quick actions"
					font.pixelSize: Theme.fontSizeLarge
					font.bold: true
				}

				StyledText {
					text: "Drag or Shift+Arrows · Enter toggle"
					font.pixelSize: Theme.fontSizeTiny
					color: Theme.textDim
				}
			}

			Status {
				visible: Prefs.changed("quickActions")
				run: () => {
					Prefs.reset("quickActions");
					win.editInAvailable = false;
					win.editIndex = Math.min(win.editIndex, win.activeTileSpecs.length - 1);
				}
				key: "R"

				LineIcon {
					anchors.verticalCenter: parent.verticalCenter
					name: "rotate-ccw"
					size: 14
					color: Theme.textDim
				}

				StyledText {
					anchors.verticalCenter: parent.verticalCenter
					text: "Reset"
					font.pixelSize: Theme.fontSizeSmall
				}
			}

			TextButton {
				primary: true
				text: "Done"
				implicitHeight: Theme.controlHeight
				onClicked: win.exitEdit()
			}
		}

		SliderRow {
			id: volRow
			visible: !win.editing
			current: win.navRow === 0
			icon: Audio.icon
			label: !ready ? "…" : Audio.muted ? "Muted" : Audio.volume + "%"
			ready: Audio.ready
			muted: Audio.muted
			value: Audio.volume
			iconInteractive: true
			wheelStep: 2
			key: "S"
			onSelectRequested: win.navRow = 0
			onIconClicked: Audio.toggleMute()
			onScrubbed: v => Audio.setVolume(v)
			// Devices and the microphone.
			pageName: "Sound"
			onPageRequested: win.subView = "sound"
		}

		SliderRow {
			id: briRow
			visible: !win.editing && Brightness.percent >= 0
			current: win.navRow === 1 && visible
			icon: "sun"
			label: Brightness.percent + "%"
			ready: visible
			value: Brightness.percent
			key: "D"
			onSelectRequested: win.navRow = 1
			onScrubbed: v => {
				win.navRow = 1;
				Brightness.setPercent(v);
			}
			pageName: "Display settings"
			onPageRequested: Panels.open("launcher", "settings", { section: "displays", back: { panel: "actions" } })
		}

		// Live 2-column tile grid and available shelf under one drag-and-drop overlay in edit mode.
		Item {
			id: gridHost
			Layout.fillWidth: true
			implicitHeight: editCol.implicitHeight

			ColumnLayout {
				id: editCol
				anchors.left: parent.left
				anchors.right: parent.right
				spacing: 10

				GridLayout {
					id: tileGrid
					Layout.fillWidth: true
					columns: 2
					columnSpacing: 8
					rowSpacing: 8

					Repeater {
						id: tileRepeater
						model: win.activeTileSpecs

						delegate: Tile {
							required property var modelData
							required property int index
							tileIndex: index
							tileId: modelData.id
							key: modelData.key
							title: modelData.title
							icon: modelData.icon
							subtitle: modelData.subtitle
							active: modelData.active
							tint: modelData.tint
							page: modelData.page
							toggle: modelData.toggle
						}
					}
				}

				// Available tiles shelf shown directly below the active grid during live edit.
				Rectangle {
					visible: win.editing && win.inactiveTileSpecs.length > 0
					Layout.fillWidth: true
					Layout.preferredHeight: 1
					color: Theme.border
				}

				StyledText {
					visible: win.editing && win.inactiveTileSpecs.length > 0
					text: "AVAILABLE"
					font.pixelSize: Theme.fontSizeTiny
					font.bold: true
					font.letterSpacing: 0.8
					color: Theme.textMuted
				}

				GridLayout {
					id: availGrid
					visible: win.editing && win.inactiveTileSpecs.length > 0
					Layout.fillWidth: true
					columns: 2
					columnSpacing: 8
					rowSpacing: 6

					Repeater {
						model: win.inactiveTileSpecs

						delegate: Rectangle {
							id: availTile
							required property var modelData
							required property int index
							readonly property bool selected: win.editing && win.editInAvailable && win.editIndex === index

							Layout.fillWidth: true
							Layout.preferredWidth: 1
							Layout.preferredHeight: 46
							radius: Theme.roundingElement
							opacity: win.dragId === availTile.modelData.id ? 0.25 : 1
							color: availTile.selected ? Theme.hoverBg : Theme.raised
							border.color: availTile.selected ? Theme.accentBlue : Theme.tileBorder
							border.width: availTile.selected ? Theme.borderSize : Theme.hairline

							Behavior on color { ColorAnimation { duration: Theme.animFast } }
							Behavior on opacity { NumberAnimation { duration: Theme.animFast } }

							RowLayout {
								anchors.fill: parent
								anchors.leftMargin: 10
								anchors.rightMargin: 10
								spacing: 8

								Rectangle {
									Layout.preferredWidth: 28
									Layout.preferredHeight: 28
									radius: Theme.roundingSubtle
									color: Theme.raisedBg

									LineIcon {
										anchors.centerIn: parent
										name: availTile.modelData.icon
										size: 15
										color: availTile.selected ? Theme.textMain : Theme.textDim
									}
								}

								StyledText {
									Layout.fillWidth: true
									text: availTile.modelData.title
									font.pixelSize: Theme.fontSizeSmall
									color: availTile.selected ? Theme.textMain : Theme.textDim
									elide: Text.ElideRight
								}

								StyledText {
									text: "+"
									font.pixelSize: Theme.fontSizeLarge
									font.bold: true
									color: availTile.selected ? Theme.accentBlue : Theme.textMuted
								}
							}
						}
					}
				}
			}

			// Drag & remove overlay active only in edit mode so mid-drag model updates never drop the pointer.
			MouseArea {
				id: dragOverlay
				anchors.fill: editCol
				visible: win.editing
				hoverEnabled: true
				z: 10
				cursorShape: win.dragId !== "" ? Qt.ClosedHandCursor : Qt.OpenHandCursor

				property int pressIdx: -1
				property bool pressFromAvailable: false
				property real pressX: 0
				property real pressY: 0
				property real grabOffX: 0
				property real grabOffY: 0
				property bool hitRemove: false
				property var dragSpec: null

				readonly property real cellW: (tileGrid.width - 8) / 2
				readonly property real cellStrideX: cellW + 8
				readonly property real cellStrideY: win.tileHeight + 8
				readonly property real availStrideY: 46 + 6

				function cellAt(px: real, py: real): int {
					var col = px >= cellStrideX ? 1 : 0;
					var row = Math.max(0, Math.floor(py / cellStrideY));
					return row * 2 + col;
				}

				function availCellAt(px: real, py: real): int {
					if (!availGrid.visible || py < availGrid.y || py > availGrid.y + availGrid.height)
						return -1;
					var col = px >= cellStrideX ? 1 : 0;
					var row = Math.max(0, Math.floor((py - availGrid.y) / availStrideY));
					var idx = row * 2 + col;
					return idx >= 0 && idx < win.inactiveTileSpecs.length ? idx : -1;
				}

				function isOnRemove(px: real, py: real, idx: int): bool {
					if (win.activeTileSpecs.length <= 1)
						return false;
					var col = idx % 2;
					var row = Math.floor(idx / 2);
					var localX = px - col * cellStrideX;
					var localY = py - row * cellStrideY;
					return localX >= cellW - 30 && localX <= cellW && localY >= 0 && localY <= 30;
				}

				function resetDrag(): void {
					win.dragId = "";
					pressIdx = -1;
					pressFromAvailable = false;
					hitRemove = false;
					dragSpec = null;
				}

				onPressed: mouse => {
					if (mouse.y <= tileGrid.height) {
						var idx = cellAt(mouse.x, mouse.y);
						if (idx < 0 || idx >= win.activeTileSpecs.length) {
							resetDrag();
							return;
						}
						win.editInAvailable = false;
						win.editIndex = idx;
						pressIdx = idx;
						pressFromAvailable = false;
						pressX = mouse.x;
						pressY = mouse.y;
						var col = idx % 2;
						var row = Math.floor(idx / 2);
						grabOffX = mouse.x - col * cellStrideX;
						grabOffY = mouse.y - row * cellStrideY;
						hitRemove = isOnRemove(mouse.x, mouse.y, idx);
						dragSpec = win.activeTileSpecs[idx];
						mainPage.forceActiveFocus();
						return;
					}
					var availIdx = availCellAt(mouse.x, mouse.y);
					if (availIdx < 0) {
						resetDrag();
						return;
					}
					win.editInAvailable = true;
					win.editIndex = availIdx;
					pressIdx = availIdx;
					pressFromAvailable = true;
					pressX = mouse.x;
					pressY = mouse.y;
					var aCol = availIdx % 2;
					var aRow = Math.floor(availIdx / 2);
					grabOffX = mouse.x - aCol * cellStrideX;
					grabOffY = Math.min(win.tileHeight / 2, Math.max(0, mouse.y - (availGrid.y + aRow * availStrideY)));
					hitRemove = false;
					dragSpec = win.inactiveTileSpecs[availIdx];
					mainPage.forceActiveFocus();
				}

				onPositionChanged: mouse => {
					if (pressIdx < 0) {
						if (mouse.y <= tileGrid.height) {
							var hoverIdx = cellAt(mouse.x, mouse.y);
							if (hoverIdx >= 0 && hoverIdx < win.activeTileSpecs.length) {
								win.editInAvailable = false;
								win.editIndex = hoverIdx;
							}
						} else {
							var availHover = availCellAt(mouse.x, mouse.y);
							if (availHover >= 0) {
								win.editInAvailable = true;
								win.editIndex = availHover;
							}
						}
						return;
					}
					if (hitRemove)
						return;
					if (win.dragId === "" && Math.hypot(mouse.x - pressX, mouse.y - pressY) > 6 && dragSpec) {
						win.dragId = dragSpec.id;
					}
					if (win.dragId === "")
						return;
					dragGhost.x = Math.max(-8, Math.min(gridHost.width - dragGhost.width + 8, mouse.x - grabOffX));
					dragGhost.y = Math.max(-8, Math.min(gridHost.height - dragGhost.height + 8, mouse.y - grabOffY));
					if (pressFromAvailable) {
						if (mouse.y <= tileGrid.height + 16) {
							var insertAt = Math.max(0, Math.min(win.activeTileSpecs.length, cellAt(mouse.x, mouse.y)));
							win.insertActiveTile(dragSpec.id, insertAt);
							pressFromAvailable = false;
							win.editInAvailable = false;
							win.editIndex = insertAt;
						}
						return;
					}
					var target = Math.max(0, Math.min(win.activeTileSpecs.length - 1, cellAt(mouse.x, mouse.y)));
					var cur = win.activeTileSpecs.findIndex(t => t.id === win.dragId);
					if (cur >= 0 && target !== cur) {
						win.moveActiveTile(cur, target);
						win.editIndex = target;
					}
				}

				onReleased: mouse => {
					if (pressFromAvailable && win.dragId === "" && dragSpec)
						win.addAvailableTile(dragSpec.id);
					else if (hitRemove && pressIdx >= 0 && dragSpec && isOnRemove(mouse.x, mouse.y, pressIdx))
						win.removeActiveTile(dragSpec.id);
					resetDrag();
				}

				onCanceled: resetDrag()
			}

			// Floating lifted preview card while dragging a tile.
			Rectangle {
				id: dragGhost
				visible: win.editing && win.dragId !== "" && dragOverlay.dragSpec !== null
				z: 20
				width: dragOverlay.cellW
				height: win.tileHeight
				scale: 1.03
				radius: Theme.roundingElement
				color: dragOverlay.dragSpec?.active ? Theme.tint(dragOverlay.dragSpec.tint) : Theme.surface
				border.color: Theme.accentBlue
				border.width: Theme.borderSize
				opacity: 0.96

				RowLayout {
					anchors.fill: parent
					anchors.leftMargin: 10
					anchors.rightMargin: 10
					spacing: 10

					Rectangle {
						Layout.preferredWidth: 42
						Layout.preferredHeight: 42
						radius: Theme.roundingSubtle
						color: dragOverlay.dragSpec?.active ? dragOverlay.dragSpec.tint : Theme.raisedBg

						LineIcon {
							anchors.centerIn: parent
							name: dragOverlay.dragSpec?.icon ?? ""
							size: 22
							color: dragOverlay.dragSpec?.active ? Theme.bgMain : Theme.textMain
						}
					}

					StyledText {
						Layout.fillWidth: true
						text: dragOverlay.dragSpec?.title ?? ""
						font.bold: true
						elide: Text.ElideRight
					}
				}
			}
		}
			}
		}
	}

	SoundSubView {
		id: soundPage
		anchors.fill: parent
		visible: win.subView === "sound"
		onBackRequested: win.subView = "main"
	}

	SubViewPage {
		id: nightPage
		anchors.fill: parent
		visible: win.subView === "nightlight"
		title: "Warm light"
		subtitle: "From " + Modes.nightStart + " to " + Modes.dayStart
		enabledState: Modes.nightLight
		tone: Theme.warning
		toggleKey: "W"
		onBackRequested: win.subView = "main"
		onToggleRequested: Modes.toggleNightLight()

		Keys.onPressed: event => {
			var key = event.key;
			if (key === Qt.Key_H || key === Qt.Key_Left) {
				Modes.setNightLightKelvin(Math.min(Modes.nightLightWeakest, Modes.nightLightKelvin + 100));
			} else if (key === Qt.Key_L || key === Qt.Key_Right) {
				Modes.setNightLightKelvin(Math.max(Modes.nightLightStrongest, Modes.nightLightKelvin - 100));
			} else if (key === Qt.Key_Space || key === Qt.Key_W) {
				event.isAutoRepeat || Modes.toggleNightLight();
			} else if (key === Qt.Key_O) {
				event.isAutoRepeat || Panels.open("launcher", "settings", { section: "desktop", back: { panel: "actions", mode: "nightlight" } });
			} else if (ListNav.back(event)) {
				nightPage.backRequested();
			} else {
				return;
			}
			event.accepted = true;
		}

		SliderRow {
			current: false
			icon: "moon"
			label: Modes.nightLightStrength + "%"
			ready: true
			muted: !Modes.nightLight
			tone: Theme.warning
			value: Modes.nightLightStrength
			iconInteractive: true
			onIconClicked: Modes.toggleNightLight()
			onScrubbed: v => Modes.setNightLightKelvin(Modes.kelvinFor(v))
			pageName: "Warm light schedule"
			onPageRequested: Panels.open("launcher", "settings", { section: "desktop", back: { panel: "actions", mode: "nightlight" } })
		}
	}

	FocusSubView {
		id: focusPage
		anchors.fill: parent
		visible: win.subView === "focus"
		onBackRequested: win.subView = "main"
	}

	NetworkSubView {
		id: networkPage
		panelOpen: win.settled
		anchors.fill: parent
		visible: win.subView === "network" || win.subView === "wifi"
		onBackRequested: win.subView = "main"
	}

	BluetoothSubView {
		id: btPage
		panelOpen: win.settled
		anchors.fill: parent
		visible: win.subView === "bluetooth"
		onBackRequested: win.subView = "main"
	}

	RecordSubView {
		id: recordPage
		anchors.fill: parent
		visible: win.subView === "record"
		onBackRequested: win.subView = "main"
	}
	}
}
