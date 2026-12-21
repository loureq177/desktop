import ".."
import "../widgets"
import "../widgets/Input.js" as ListNav
import Quickshell
import QtQuick
import QtQuick.Effects
import QtQuick.Layouts

// A tray app's menu under its icon; a submenu opens in its place with a way back.
PopupWindow {
	id: root

	property var menu: null
	property var trail: []
	property int selectedIndex: -1
	readonly property var current: trail.length > 0 ? trail[trail.length - 1] : menu
	readonly property var entries: (opener.children?.values ?? []).filter(e => e)
	readonly property var actionable: entries.filter(e => !e.isSeparator && e.enabled)
	readonly property bool tickRoom: entries.some(e => e.buttonType !== QsMenuButtonType.None)

	property bool shown: false

	function open(item: Item, handle: var): void {
		menu = handle;
		trail = [];
		selectedIndex = -1;
		anchor.item = item;
		shown = true;
	}

	function close(): void {
		shown = false;
	}

	function pick(entry: var): void {
		if (entry.hasChildren) {
			trail = trail.concat([entry]);
			selectedIndex = -1;
			return;
		}
		entry.triggered();
		close();
	}

	readonly property int shadowPad: 16
	readonly property bool barBottom: Prefs.values.barPosition === "bottom"
	property real progress: 0

	visible: shown || progress > 0
	anchor.rect.x: -shadowPad
	anchor.rect.y: anchor.item ? (barBottom ? -6 : anchor.item.height + 6) : 0
	anchor.rect.height: 1
	anchor.edges: barBottom ? Edges.Bottom : Edges.Top
	anchor.gravity: barBottom ? Edges.Top : Edges.Bottom
	grabFocus: shown
	color: "transparent"
	implicitWidth: card.width + shadowPad * 2
	implicitHeight: card.height + shadowPad * 2

	onShownChanged: {
		glideAnim.stop();
		glideAnim.to = shown ? 1 : 0;
		glideAnim.easing.type = shown ? Easing.BezierSpline : Easing.InCubic;
		glideAnim.start();
	}
	onVisibleChanged: {
		if (!visible) {
			shown = false;
			progress = 0;
			trail = [];
			selectedIndex = -1;
		}
	}

	QsMenuOpener {
		id: opener
		menu: root.current
	}

	RectangularShadow {
		x: card.x
		y: card.y
		width: card.width
		height: card.height
		scale: card.scale
		transformOrigin: card.transformOrigin
		opacity: card.opacity
		radius: Theme.roundingShown
		offset.y: 8
		blur: 20
		color: Theme.alpha(Theme.shadow, 0.42)
	}

	Rectangle {
		id: card

		x: root.shadowPad
		y: 4 + (1 - root.progress) * -6
		width: Math.max(180, Math.min(320, column.implicitWidth + 12))
		height: column.implicitHeight + 12
		scale: 0.96 + 0.04 * root.progress
		transformOrigin: Item.Top
		opacity: root.progress
		color: "transparent"
		focus: true

		Squircle {
			anchors.fill: parent
			z: -1
			color: Theme.surface
			borderColor: Theme.border
			borderWidth: Theme.borderSize
		}

		Keys.onPressed: event => {
			if (event.key === Qt.Key_Escape) {
				root.close();
			} else if (ListNav.back(event) && root.trail.length > 0) {
				root.trail = root.trail.slice(0, -1);
				root.selectedIndex = -1;
			} else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
				var cur = root.actionable[root.selectedIndex];
				if (cur)
					root.pick(cur);
			} else {
				var next = ListNav.step(event, root.actionable.length, root.selectedIndex);
				if (next < 0)
					return;
				root.selectedIndex = next;
			}
			event.accepted = true;
		}

		NumberAnimation {
			id: glideAnim
			target: root
			property: "progress"
			duration: Theme.animFast
			easing.bezierCurve: Theme.easeOutQuint
		}

		ColumnLayout {
			id: column
			anchors.fill: parent
			anchors.margins: 6
			spacing: 0

			MenuRow {
				visible: root.trail.length > 0
				icon: "arrow-left"
				text: root.trail[root.trail.length - 1]?.text ?? ""
				onClicked: {
					root.trail = root.trail.slice(0, -1);
					root.selectedIndex = -1;
				}
			}

			Repeater {
				model: root.entries

				delegate: Item {
					id: slot
					required property var modelData
					readonly property bool isSep: slot.modelData?.isSeparator ?? true

					Layout.fillWidth: true
					implicitWidth: isSep ? 0 : row.implicitWidth
					implicitHeight: isSep ? 9 : row.implicitHeight

					Rectangle {
						visible: slot.isSep
						anchors.centerIn: parent
						width: parent.width - 12
						height: 1
						color: Theme.border
					}

					MenuRow {
						id: row
						visible: !slot.isSep
						anchors.fill: parent
						text: slot.isSep ? "" : (slot.modelData?.text ?? "").replace(/_(?=\S)/, "")
						enabled: !slot.isSep && (slot.modelData?.enabled ?? false)
						highlighted: !slot.isSep && root.actionable[root.selectedIndex] === slot.modelData
						checked: !slot.isSep && slot.modelData?.buttonType !== QsMenuButtonType.None && slot.modelData?.checkState === Qt.Checked
						submenu: !slot.isSep && (slot.modelData?.hasChildren ?? false)
						onClicked: if (slot.modelData) root.pick(slot.modelData)
					}
				}
			}
		}
	}

	component MenuRow: Rectangle {
		id: row

		property string text: ""
		property string icon: ""
		property bool checked: false
		property bool submenu: false
		property bool highlighted: false
		signal clicked()

		Layout.fillWidth: true
		implicitWidth: line.implicitWidth + 20
		implicitHeight: Theme.controlHeight
		radius: Theme.roundingElement
		color: (area.containsMouse || highlighted) && enabled ? Theme.selectionBg : "transparent"

		Behavior on color { ColorAnimation { duration: Theme.animFast } }

		RowLayout {
			id: line
			anchors.fill: parent
			anchors.leftMargin: 8
			anchors.rightMargin: 8
			spacing: 8

			LineIcon {
				visible: row.icon !== "" || root.tickRoom
				name: row.icon !== "" ? row.icon : row.checked ? "check" : ""
				size: 14
				color: Theme.textMain
				Layout.preferredWidth: 14
			}

			StyledText {
				Layout.fillWidth: true
				text: row.text
				textFormat: Text.PlainText
				elide: Text.ElideRight
				font.pixelSize: Theme.fontSizeSmall
				color: row.enabled ? Theme.textMain : Theme.textDim
			}

			LineIcon {
				visible: row.submenu
				name: "chevron-right"
				size: 14
				color: Theme.textDim
			}
		}

		MouseArea {
			id: area
			anchors.fill: parent
			hoverEnabled: true
			cursorShape: row.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
			onClicked: {
				if (row.enabled)
					row.clicked();
			}
		}
	}
}
