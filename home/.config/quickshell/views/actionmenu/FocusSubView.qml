import "../.."
import "../../widgets"
import "../../widgets/Input.js" as ListNav
import "."
import QtQuick
import QtQuick.Layouts

// How long Focus stays on: a pick turns it on and goes back. Under it, what Focus changes besides.
SubViewPage {
	id: root

	title: "Focus"
	subtitle: !Modes.focus ? "" : Modes.focusUntil > 0
		? "Until " + Modes.clockText(Modes.focusUntil) : "Until turned off"
	enabledState: Modes.focus
	tone: Theme.warning
	toggleKey: "F"
	onToggleRequested: Modes.focus = !Modes.focus

	readonly property double now: visible ? Panels.now.getTime() : 0
	readonly property var choices: [
		{ name: "Until turned off", minutes: 0 },
		{ name: "30 minutes", minutes: 30 },
		{ name: "1 hour", minutes: 60 },
		{ name: "2 hours", minutes: 120 },
		{ name: "Until morning", until: morning(now) }
	]
	readonly property var options: [
		{ key: "focusWallpaper", text: "Black wallpaper", hotkey: "W" },
		{ key: "focusDim", text: "Dim other windows", hotkey: "D" }
	]
	property int navRow: 0
	readonly property int rowCount: choices.length + options.length

	function morning(from: double): double {
		var [h, m] = (Modes.dayStart || "06:00").split(":").map(Number);
		var d = new Date(from);
		if (d.getHours() > h || (d.getHours() === h && d.getMinutes() >= m))
			d.setDate(d.getDate() + 1);
		d.setHours(h, m, 0, 0);
		return d.getTime();
	}

	function endOf(c): double {
		return c.until ?? (c.minutes > 0 ? now + c.minutes * 60000 : 0);
	}

	function pick(c): void {
		Modes.focusFor(c.minutes ?? 0, c.until ?? 0);
		root.backRequested();
	}

	function flip(key: string): void {
		Prefs.set(key, !Prefs.values[key]);
	}

	function activateRow(index: int): void {
		if (index < choices.length)
			pick(choices[index]);
		else if (index < rowCount)
			flip(options[index - choices.length].key);
	}

	onVisibleChanged: {
		if (visible)
			navRow = 0;
	}

	Keys.onPressed: event => {
		var row = ListNav.step(event, rowCount, navRow);
		if (row >= 0) {
			navRow = row;
		} else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
			event.isAutoRepeat || root.activateRow(navRow);
		} else if (event.key === Qt.Key_Space) {
			if (!event.isAutoRepeat) {
				if (navRow >= choices.length)
					root.flip(options[navRow - choices.length].key);
				else
					Modes.focus = !Modes.focus;
			}
		} else if (event.key === Qt.Key_F) {
			event.isAutoRepeat || (Modes.focus = !Modes.focus);
		} else if (event.key === Qt.Key_W || event.key === Qt.Key_D) {
			event.isAutoRepeat || root.flip(event.key === Qt.Key_W ? "focusWallpaper" : "focusDim");
		} else if (ListNav.back(event)) {
			root.backRequested();
		} else {
			return;
		}
		event.accepted = true;
	}

	Repeater {
		model: root.choices

		delegate: Rectangle {
			id: row

			required property var modelData
			required property int index
			readonly property bool selected: root.navRow === index
			readonly property double end: root.endOf(modelData)

			Layout.fillWidth: true
			Layout.preferredHeight: Theme.rowHeightDrawer
			radius: Theme.roundingElement
			color: rowArea.containsMouse ? Theme.hoverBg : Theme.raised
			border.color: Theme.tileBorder
			border.width: Theme.hairline

			Behavior on color { ColorAnimation { duration: Theme.animFast } }

			ListHighlight { selected: row.selected }
			HoverSelect { onSelected: root.navRow = row.index }

			MouseArea {
				id: rowArea
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: {
					root.navRow = row.index;
					root.pick(row.modelData);
				}
			}

			RowLayout {
				anchors.fill: parent
				anchors.leftMargin: 12
				anchors.rightMargin: 12
				spacing: 10

				StyledText {
					Layout.fillWidth: true
					text: row.modelData.name
					elide: Text.ElideRight
				}

				StyledText {
					visible: row.end > 0
					text: "Until " + Modes.clockText(row.end)
					tabular: true
					font.pixelSize: Theme.fontSizeSmall
					color: Theme.textDim
				}
			}
		}
	}

	Rectangle {
		Layout.fillWidth: true
		Layout.preferredHeight: 1
		color: Theme.border
	}

	Repeater {
		model: root.options

		delegate: Rectangle {
			id: option

			required property var modelData
			required property int index
			readonly property int rowIndex: root.choices.length + index
			readonly property bool selected: root.navRow === rowIndex

			Layout.fillWidth: true
			Layout.preferredHeight: Theme.rowHeightDrawer
			radius: Theme.roundingElement
			color: area.containsMouse ? Theme.hoverBg : "transparent"

			Behavior on color { ColorAnimation { duration: Theme.animFast } }

			ListHighlight { selected: option.selected }
			HoverSelect { onSelected: root.navRow = option.rowIndex }

			MouseArea {
				id: area
				anchors.fill: parent
				hoverEnabled: true
				cursorShape: Qt.PointingHandCursor
				onClicked: {
					root.navRow = option.rowIndex;
					root.flip(option.modelData.key);
				}
			}

			RowLayout {
				anchors.fill: parent
				anchors.leftMargin: 12
				anchors.rightMargin: 4
				spacing: 10

				StyledText {
					Layout.fillWidth: true
					text: option.modelData.text
					elide: Text.ElideRight
				}

				HotkeyHint {
					key: option.modelData.hotkey
					lit: option.selected || area.containsMouse
				}

				Toggle {
					on: Prefs.values[option.modelData.key]
					tone: Theme.warning
					interactive: true
					onToggled: {
						root.navRow = option.rowIndex;
						root.flip(option.modelData.key);
					}
				}
			}
		}
	}
}
