import "../.."
import "../../widgets"
import "../../widgets/ListNav.js" as ListNav
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Every open window, on any workspace or special, most recently used first, with its live
// picture: Enter or a click goes to it, Delete or a middle click closes it.
LauncherPane {
	id: pane

	// { address, title, name, icon, place, workspace, special, toplevel }
	property var windows: []
	// Windows are asked for and captured only from opened() to closed().
	property bool active: false
	// Pick index 1 (previous window) once refreshToplevels() delivers the list.
	property bool pickPrevious: false
	// Where to go once the launcher has let go of the keyboard: until then Hyprland refuses
	// any window the focus.
	property string goingTo: ""

	icon: "app-window"
	placeholder: "Search windows…"
	grid: true
	preferredHeight: count === 0 ? 72 : Math.ceil(count / columns) * cellHeight
	readonly property var current: items[cells.currentIndex] ?? null
	footer: current ? (current.special ? current.place : "Workspace " + current.workspace) + " · Enter: switch · Delete: close" : ""

	readonly property var items: {
		var needle = query.trim().toLowerCase();
		return windows.filter(w => (w.name + " " + w.title + " " + w.place).toLowerCase().includes(needle));
	}
	readonly property int count: items.length
	readonly property int columns: 2
	readonly property int inset: 3
	readonly property int labelHeight: 34
	// Room for the scroll bar while the cells run past the pane.
	readonly property int gutter: Math.ceil(count / columns) * ((width / columns - inset * 2) * 10 / 16 + labelHeight + inset * 2) > height ? 10 : 0
	readonly property real cellWidth: (width - gutter) / columns
	readonly property real pictureHeight: (cellWidth - inset * 2) * 10 / 16
	readonly property real cellHeight: pictureHeight + labelHeight + inset * 2

	function step(delta: int, repeat: bool): void {
		cells.currentIndex = ListNav.wrap(cells.currentIndex, delta * columns, count, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
		cells.currentIndex = ListNav.wrap(cells.currentIndex, delta, count, repeat);
	}

	function activate(): void {
		cells.activated(cells.currentIndex);
	}

	function removeValue(): void {
		closeWindow(cells.currentIndex);
	}

	// The window before the one in use: the first one is where you already are.
	function opened(): void {
		active = true;
		pickPrevious = true;
		goingTo = "";
		cells.positionViewAtBeginning();
		Hyprland.refreshToplevels();
		rebuild();
	}

	function closed(): void {
		active = false;
		pickPrevious = false;
		windows = [];
	}

	// The launcher is gone from the screen.
	function arrive(): void {
		if (goingTo !== "")
			Hypr.dispatch("hl.dsp.focus({ window = " + Hypr.quote("address:" + goingTo) + " })");
		goingTo = "";
	}

	function closeWindow(index: int): void {
		var w = items[index];
		if (w)
			Hypr.dispatch("hl.dsp.window.close({ window = " + Hypr.quote("address:" + w.address) + " })");
	}

	function iconOf(special: var, entry: var): string {
		var name = special?.appIcon && special.appIcon !== "web-browser" ? special.appIcon : entry?.icon ?? "";
		if (name.startsWith("icons/"))
			return "file://" + Quickshell.shellDir + "/" + name;
		return name ? Quickshell.iconPath(name, true) : "";
	}

	// Hyprland's own record of each window, filled in by refreshToplevels(); the list follows it.
	readonly property var clients: active ? Hyprland.toplevels.values.map(t => t.lastIpcObject) : []
	// Every window known in full: until then an empty list is no news.
	readonly property bool loaded: clients.every(c => !!c.address)
	onClientsChanged: Qt.callLater(rebuild)

	function rebuild(): void {
		if (!active)
			return;
		var keep = cells.currentIndex;
		windows = clients.filter(c => c.address && c.mapped && !c.hidden).sort((a, b) => a.focusHistoryID - b.focusHistoryID).map(c => {
			var specialName = c.workspace.name.startsWith("special:") ? c.workspace.name.slice(8) : "";
			var special = specialName ? Specials.find(specialName) : null;
			var entry = DesktopEntries.heuristicLookup(c.class);
			var name = special?.app ?? entry?.name ?? c.class;
			var title = c.title || "";
			if (title.startsWith(name + ": "))
				title = title.slice(name.length + 2);
			return {
				address: c.address,
				title: title,
				name: name,
				icon: iconOf(special, entry),
				special: specialName !== "",
				workspace: c.workspace?.name ?? "",
				place: special?.title ?? (specialName || (c.workspace?.name ? String(c.workspace.name) : "")),
				toplevel: Hyprland.toplevels.values.find(t => "0x" + t.address === c.address) ?? null
			};
		});
		if (pickPrevious && count > 1) {
			cells.currentIndex = 1;
			pickPrevious = false;
		} else {
			if (loaded)
				pickPrevious = false;
			cells.currentIndex = Math.min(keep, Math.max(count - 1, 0));
		}
	}

	onQueryChanged: {
		pickPrevious = false;
		cells.currentIndex = 0;
	}

	Connections {
		target: Hyprland
		enabled: pane.active
		function onRawEvent(ev) {
			if (["openwindow", "closewindow", "windowtitlev2", "movewindowv2"].includes(ev.name))
				Hyprland.refreshToplevels();
		}
	}

	GridView {
		id: cells

		signal activated(int index)

		anchors.fill: parent
		anchors.rightMargin: pane.gutter
		clip: true
		cellWidth: pane.cellWidth
		cellHeight: pane.cellHeight
		model: pane.items
		highlightFollowsCurrentItem: false
		onCurrentIndexChanged: scrolling.reveal(currentIndex)
		onActivated: index => {
			var w = pane.items[index];
			if (!w)
				return;
			pane.goingTo = w.address;
			Panels.close("launcher");
		}

		WheelScroll {
			id: scrolling
			flickable: cells
		}

		ScrollBar.vertical: ThinScrollBar {
			parent: pane
			anchors.top: cells.top
			anchors.bottom: cells.bottom
			anchors.right: parent.right
		}

		delegate: ListRow {
			id: cell

			required property var modelData

			width: pane.cellWidth
			height: pane.cellHeight
			inset: pane.inset
			pressDepth: 0.97

			// Each cell's own, fading as the tiles of Actions do.
			FadeHighlight {
				anchors.margins: pane.inset
				radius: Theme.roundingElement
				selected: cell.selected
			}

			// The app and what its window says, above its picture.
			RowLayout {
				anchors.left: parent.left
				anchors.right: parent.right
				anchors.leftMargin: 10
				anchors.rightMargin: 10
				y: pane.inset
				height: pane.labelHeight
				spacing: 8

				IconImage {
					visible: cell.modelData.icon !== ""
					implicitSize: 20
					source: cell.modelData.icon
				}

				StyledText {
					Layout.maximumWidth: cell.width * 0.5
					text: cell.modelData.name
					font.bold: true
					elide: Text.ElideRight
				}

				StyledText {
					Layout.fillWidth: true
					visible: text !== ""
					text: cell.modelData.title !== cell.modelData.name ? cell.modelData.title : ""
					font.pixelSize: Theme.fontSizeSmall
					color: Theme.textDim
					elide: Text.ElideRight
				}

				Rectangle {
					visible: cell.modelData.place !== ""
					Layout.preferredWidth: placeLabel.implicitWidth + 10
					Layout.preferredHeight: 20
					radius: Theme.roundingSubtle
					color: cell.modelData.special ? Theme.tint() : Theme.raisedBg

					StyledText {
						id: placeLabel
						anchors.centerIn: parent
						text: cell.modelData.place
						mono: !cell.modelData.special
						font.pixelSize: Theme.fontSizeTiny
						color: cell.modelData.special ? Theme.accentBlue : Theme.textDim
					}
				}

				CloseButton {
					implicitWidth: Theme.controlHeightSmall
					implicitHeight: Theme.controlHeightSmall
					opacity: cell.hovered || cell.selected ? 1 : 0
					visible: opacity > 0
					onClicked: pane.closeWindow(cell.index)
				}
			}

			// A see-through window (Ghostty) over the terminal's colour, not over what is behind the launcher.
			Rectangle {
				x: picture.x
				y: picture.y
				width: picture.width * picture.k
				height: picture.height * picture.k
				color: Theme.bgMain
				visible: picture.hasContent
			}

			// Shrunk through mipmaps: sampled straight at a fifth of its size, text breaks apart.
			ScreencopyView {
				id: picture
				readonly property real k: sourceSize.width > 0 ? Math.min((pane.cellWidth - pane.inset * 4) / sourceSize.width, (pane.pictureHeight - 4) / sourceSize.height) : 0
				x: (parent.width - width * k) / 2
				y: pane.inset + pane.labelHeight + (pane.pictureHeight - height * k) / 2
				width: sourceSize.width
				height: sourceSize.height
				transformOrigin: Item.TopLeft
				scale: k
				captureSource: cell.modelData.toplevel?.wayland ?? null
				live: pane.active
				layer.enabled: true
				layer.mipmap: true
				layer.smooth: true
				// Three times the cell: as sharp as the whole window, a fraction of the memory.
				layer.textureSize: Qt.size(Math.min(width, Math.ceil(width * k * 3)), Math.min(height, Math.ceil(height * k * 3)))
			}

			MouseArea {
				anchors.fill: parent
				acceptedButtons: Qt.MiddleButton
				onClicked: pane.closeWindow(cell.index)
			}
		}
	}

	StyledText {
		visible: pane.count === 0 && pane.loaded
		anchors.centerIn: parent
		font.pixelSize: Theme.fontSizeSmall
		color: Theme.textDim
		text: pane.windows.length === 0 ? "No open windows" : "Nothing matches"
	}
}
