import ".."
import "../widgets"
import "../widgets/Input.js" as ListNav
import "./actionmenu"
import QtQuick
import QtQuick.Layouts

// Volume, brightness and the switches of the desktop, with a page of their
// own for the sound, Network, Bluetooth, the night light and Focus.
Drawer {
	id: win

	name: "actions"
	// "main", or the page of the volume or of one tile ("sound", "network", "bluetooth", "nightlight", "focus", "record").
	property string subView: "main"
	property string prevSubView: "main"
	readonly property var pages: ({ main: mainPage, sound: soundPage, network: networkPage, wifi: networkPage, bluetooth: btPage, nightlight: nightPage, focus: focusPage, record: recordPage })
	contentHeight: (pages[subView] ?? mainPage).implicitHeight

	// The keyboard's place: a slider's row, or a row and column of the tiles.
	property int navRow: 0
	property int navCol: 0
	readonly property var sliders: Brightness.percent >= 0 ? [volRow, briRow] : [volRow]
	readonly property var tiles: [wifiTile, btTile, nightTile, focusTile]
	readonly property int rowCount: sliders.length + 2

	function tileAt(r: int, c: int): Item {
		return r < sliders.length ? null : tiles[(r - sliders.length) * 2 + c] ?? null;
	}

	function selectTile(tile: Item): void {
		var i = tiles.indexOf(tile);
		navRow = sliders.length + Math.floor(i / 2);
		navCol = i % 2;
	}

	// Sideways the volume moves by 2%, brightness by 5%, a row of tiles to its other tile.
	function moveSide(delta: int): void {
		if (navRow === 0)
			Audio.setVolume(Audio.volume + 2 * delta);
		else if (navRow < sliders.length)
			Brightness.setPercent(Brightness.percent + 5 * delta);
		else
			navCol = delta > 0 ? 1 : 0;
	}

	onOpened: mode => {
		var next = pages[mode] ? mode : "main";
		prevSubView = next;
		subView = next;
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
			Panels.mode = subView === "main" ? "" : subView;
		if (shown && subView !== prevSubView) {
			pageShiftIn.from = subView === "main" ? -18 : 18;
			pageSwap.restart();
		}
		prevSubView = subView;
		(pages[subView] ?? mainPage).forceActiveFocus();
	}

	ParallelAnimation {
		id: pageSwap
		NumberAnimation { target: pageLayer; property: "opacity"; from: 0; to: 1; duration: Theme.animFast; easing.type: Easing.OutCubic }
		NumberAnimation { id: pageShiftIn; target: pageShift; property: "x"; from: 18; to: 0; duration: Theme.animFast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
	}

	// Brightness changed here lifts the dim behind until the row loses focus.
	readonly property bool onBrightness: shown && subView === "main" && sliders[navRow] === briRow
	onOnBrightnessChanged: Brightness.track("actions", onBrightness)
	Component.onDestruction: Brightness.track("actions", false)

	// A reading at the top; with `run`, a switch lit while `active`.
	component Status: Rectangle {
		id: status
		default property alias content: statusRow.data
		property var run: null
		property bool active: false
		property color tone: Theme.accentBlue
		property string key: ""

		implicitWidth: statusRow.implicitWidth + 20 + (key !== "" ? 12 : 0)
		implicitHeight: Theme.controlHeight
		radius: Theme.roundingElement
		color: active ? Theme.tint(tone) : statusArea.containsMouse ? Theme.track : Theme.raised
		border.color: active ? Theme.tintBorder(tone) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		MouseArea {
			id: statusArea
			anchors.fill: parent
			enabled: status.run !== null
			hoverEnabled: true
			cursorShape: Qt.PointingHandCursor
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

	// A switch, a page, or both: the badge flips the switch, the rest opens the page;
	// `command` fills it in from Commands.
	component Tile: Rectangle {
		id: tile

		property string command: ""
		readonly property var cmd: Commands.get(command)
		property string key: ""
		property string title: cmd?.name ?? ""
		property string subtitle: ""
		property string icon: cmd?.icon ?? ""
		property bool active: cmd?.active ?? false
		property color tint: cmd?.tint ?? Theme.accentBlue
		property string page: ""
		property var toggle: cmd?.run ?? null
		readonly property bool switchable: page !== "" && toggle !== null
		readonly property bool selected: win.tileAt(win.navRow, win.navCol) === tile
		readonly property bool badgeHovered: badgeArea.containsMouse

		function open(): void {
			if (page !== "")
				win.subView = page;
			else
				toggle();
		}

		function flip(): void {
			if (toggle)
				toggle();
			else
				open();
		}

		Layout.fillWidth: true
		Layout.preferredWidth: 1
		Layout.preferredHeight: Math.max(70, Theme.fontSize * 3 + 28)
		radius: Theme.roundingElement
		color: active ? Theme.tint(tint) : Theme.raised
		border.color: active ? Theme.tintBorder(tint) : Theme.tileBorder
		border.width: Theme.hairline

		Behavior on color { ColorAnimation { duration: Theme.animFast } }
		Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

		ListHighlight {
			selected: tile.selected
		}

		HoverSelect {
			onSelected: win.selectTile(tile)
		}

		Press {
			id: tilePress
			target: tile
			depth: 0.97
		}

		MouseArea {
			anchors.fill: parent
			cursorShape: Qt.PointingHandCursor
			onPressed: tilePress.restart()
			onClicked: {
				win.selectTile(tile);
				tile.open();
			}
		}

		RowLayout {
			anchors.fill: parent
			anchors.leftMargin: 10
			anchors.rightMargin: 10
			spacing: 10

			Rectangle {
				Layout.preferredWidth: 42
				Layout.preferredHeight: 42
				radius: Theme.roundingSubtle
				// The same for every tile: filled while on; only a page's tile has it as a switch of its own.
				// Off: a tint of the text with an edge, as the tile's own glass is the same dark.
				color: tile.active ? (tile.badgeHovered ? Theme.hoverOn(tile.tint) : tile.tint)
					: tile.badgeHovered ? Theme.track : Theme.raisedBg
				border.color: tile.active ? "transparent" : Theme.tileBorderHover
				border.width: Theme.hairline

				Behavior on color { ColorAnimation { duration: Theme.animFast } }
				Behavior on border.color { ColorAnimation { duration: Theme.animFast } }

				LineIcon {
					anchors.centerIn: parent
					name: tile.icon
					size: 22
					color: tile.active ? Theme.bgMain : tile.badgeHovered || tile.selected ? Theme.textMain : Theme.textDim
				}

				MouseArea {
					id: badgeArea
					anchors.fill: parent
					enabled: tile.switchable
					hoverEnabled: true
					cursorShape: Qt.PointingHandCursor
					onPressed: tilePress.restart()
					onClicked: {
						win.selectTile(tile);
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
				visible: tile.page !== ""
				text: "›"
				font.bold: true
				color: tile.selected ? Theme.textMain : Theme.textDim
			}
		}

		HotkeyHint {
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

	ColumnLayout {
		id: mainPage
		anchors.fill: parent
		spacing: 10
		focus: true
		visible: win.subView === "main"

		// Enter clicks the tile, Space its badge, O opens its page; the volume as a tile: Enter is its page,
		// Space mutes. A letter = Enter, Shift + letter = Space; only moves repeat.
		Keys.onPressed: event => {
			var moves = [Qt.Key_H, Qt.Key_J, Qt.Key_K, Qt.Key_L, Qt.Key_Left, Qt.Key_Down, Qt.Key_Up, Qt.Key_Right];
			if (event.isAutoRepeat && !moves.includes(event.key))
				return;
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
				else if (win.navRow < win.sliders.length)
					event.key === Qt.Key_Space || briRow.pageRequested();
				else if (tile)
					event.key === Qt.Key_Space ? tile.flip() : tile.open();
				break;
			case Qt.Key_O:
				if (win.navRow < win.sliders.length)
					win.sliders[win.navRow].pageRequested();
				else if (tile?.page)
					tile.open();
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
				if (event.key === awakeChip.key.charCodeAt(0)) {
					awakeChip.run();
					break;
				}
				if (event.key === recordChip.key.charCodeAt(0)) {
					(event.modifiers & Qt.ShiftModifier) ? (Modes.recording ? Modes.stopRecording() : Modes.startRecording()) : recordChip.run();
					break;
				}
				tile = win.tiles.find(t => t.key !== "" && event.key === t.key.charCodeAt(0));
				if (!tile)
					return;
				win.selectTile(tile);
				(event.modifiers & Qt.ShiftModifier) ? tile.flip() : tile.open();
			}
			event.accepted = true;
		}

		// The memory in use and Keep awake.
		RowLayout {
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
		}

		SliderRow {
			id: volRow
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
			visible: Brightness.percent >= 0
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

		GridLayout {
			id: tileGrid
			Layout.fillWidth: true
			columns: 2
			columnSpacing: 8
			rowSpacing: 8

			Tile {
				id: wifiTile
				key: "W"
				title: "Network"
				icon: System.wiredUp && !System.wifiUp ? "ethernet-port" : !System.wifiUp ? "wifi-off" : System.wifiSignal >= 0 ? System.signalIcon(System.wifiSignal) : "wifi"
				subtitle: System.wiredUp && !System.wifiUp ? "Ethernet" : System.wifiStatus
				active: System.online || System.wifiOn
				page: "network"
				toggle: () => System.toggleWifi()
			}

			Tile {
				id: btTile
				key: "B"
				title: "Bluetooth"
				icon: System.btIcon
				subtitle: System.btStatus
				active: System.btEnabled
				page: "bluetooth"
				toggle: () => System.toggleBt()
			}

			Tile {
				id: nightTile
				key: "N"
				command: "nightlight"
				subtitle: active ? Modes.nightLightStrength + "%" : ""
				page: "nightlight"
			}

			Tile {
				id: focusTile
				key: "F"
				command: "dnd"
				icon: active ? "bell-off" : "bell"
				subtitle: Modes.focusUntil > 0 ? "Until " + Modes.clockText(Modes.focusUntil)
					: !active && Modes.sharing ? "Screen shared" : ""
				page: "focus"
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
		title: "Night light"
		subtitle: "From " + Modes.nightStart + " to " + Modes.dayStart
		enabledState: Modes.nightLight
		tone: Theme.warning
		toggleKey: "N"
		onBackRequested: win.subView = "main"
		onToggleRequested: Modes.toggleNightLight()

		Keys.onPressed: event => {
			var key = event.key;
			if (key === Qt.Key_H || key === Qt.Key_Left) {
				Modes.setNightLightKelvin(Math.min(Modes.nightLightWeakest, Modes.nightLightKelvin + 100));
			} else if (key === Qt.Key_L || key === Qt.Key_Right) {
				Modes.setNightLightKelvin(Math.max(Modes.nightLightStrongest, Modes.nightLightKelvin - 100));
			} else if (key === Qt.Key_Space || key === Qt.Key_N) {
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
			pageName: "Night light schedule"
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
