import ".."
import "../widgets"
import Quickshell.Widgets
import QtQuick
import QtQuick.Layouts

// Every notification kept, by app (the app with the newest first), newest first in each:
// Enter does what a click on it does, X dismisses it, the group's X its app's all.
Drawer {
	id: win

	name: "notifications"
	// The list and Clear all under it; the drawer's most is the rest.
	contentHeight: list.count > 0 ? list.contentHeight + column.spacing + clearAll.implicitHeight : 140

	onOpened: {
		clearConfirm.reset();
		list.currentIndex = 0;
		list.forceActiveFocus();
	}

	function clearAll(pointer: bool): void {
		if (!clearConfirm.ask("clear", pointer))
			return;
		Notifications.clear();
	}

	Confirm {
		id: clearConfirm
	}

	// What the notification leads to takes the place of the center.
	function activate(nid): void {
		Notifications.activate(nid);
		Panels.close("notifications");
	}

	ColumnLayout {
		id: column
		anchors.fill: parent
		spacing: 12

		SelectList {
			id: list
			visible: count > 0
			focus: true
			Layout.fillWidth: true
			Layout.fillHeight: true
			slidingHighlight: false
			spacing: 8
			model: Notifications.history
			onActivated: index => win.activate(Notifications.history.get(index).nid)

			section.property: "appName"
			section.delegate: Item {
				id: group
				required property string section
				readonly property int count: { Notifications.history.count; return Notifications.countOf(section); }

				width: ListView.view.rowWidth
				height: 30

				RowLayout {
					anchors.fill: parent
					anchors.bottomMargin: 4
					anchors.rightMargin: 6
					spacing: 8

					IconImage {
						readonly property var first: { Notifications.history.count; return Notifications.firstOf(group.section); }
						readonly property string path: first ? Notifications.appIconFor(first.desktopEntry, first.appName, first.appIcon) : ""
						visible: path !== ""
						implicitSize: 16
						source: path
						asynchronous: true
					}

					// As the launcher's headings are.
					StyledText {
						Layout.fillWidth: true
						text: (group.section || "Other").toUpperCase()
						font.pixelSize: Theme.fontSizeTiny
						font.bold: true
						font.letterSpacing: 1
						color: Theme.textMuted
						elide: Text.ElideRight
					}

					StyledText {
						visible: group.count > 1
						text: group.count
						mono: true
						font.pixelSize: Theme.fontSizeTiny
						color: Theme.textMuted
					}

					CloseButton {
						implicitWidth: Theme.controlHeightSmall
						implicitHeight: Theme.controlHeightSmall
						onClicked: Notifications.dismissApp(group.section)
					}
				}
			}

			Keys.onPressed: event => {
				if (event.isAutoRepeat || count === 0)
					return;
				if (event.key === Qt.Key_X && (event.modifiers & Qt.ShiftModifier)) {
					win.clearAll(false);
					event.accepted = true;
				} else if (event.key === Qt.Key_X || event.key === Qt.Key_Delete) {
					Notifications.dismiss(Notifications.history.get(currentIndex).nid);
					event.accepted = true;
				} else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Space) {
					if (currentItem?.expandable)
						currentItem.expanded = !currentItem.expanded;
					event.accepted = true;
				}
			}

			delegate: NotificationCard {
				required property int index
				width: ListView.view.rowWidth
				isSelected: ListView.isCurrentItem

				HoverSelect {
					enabled: !list.dragging
					onSelected: list.currentIndex = index
				}
				onActivated: {
					list.currentIndex = index;
					win.activate(nid);
				}
				onDismissed: Notifications.dismiss(nid)
			}

			remove: Transition {
				NumberAnimation { property: "opacity"; to: 0; duration: Theme.animNormal; easing.type: Easing.OutCubic }
			}
			displaced: Transition {
				NumberAnimation { property: "y"; duration: Theme.animNormal; easing.type: Easing.OutCubic }
			}
		}

		// Under the list, at the right, as the clipboard's (asks twice).
		TextButton {
			id: clearAll
			readonly property bool armed: clearConfirm.armed !== ""
			visible: list.count > 0
			Layout.alignment: Qt.AlignRight
			icon: armed ? "triangle-alert" : "list-x"
			text: armed ? (clearConfirm.byPointer ? "Click again to clear all" : "Shift+X again to clear all") : "Clear all"
			danger: armed
			onClicked: win.clearAll(true)
		}

		Item {
			visible: list.count === 0
			Layout.fillWidth: true
			Layout.fillHeight: true

			EmptyState {
				anchors.centerIn: parent
				icon: "bell"
				text: "No notifications"
			}
		}
	}
}
