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
	contentHeight: list.showing ? list.contentHeight + column.spacing + clearAll.implicitHeight : 140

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
			readonly property bool showing: count > 0 || leaving > 0
			visible: showing
			focus: true
			Layout.fillWidth: true
			Layout.fillHeight: true
			slidingHighlight: false
			// Rows fading out, still in their places.
			property int leaving: 0
			// Gone together (Clear all, an app's X): one after another from the top.
			property var departing: []
			function depart(row): void {
				if (departing.length === 0)
					Qt.callLater(list.sendOff);
				departing.push(row);
			}
			function sendOff(): void {
				var rows = departing.sort((a, b) => a.y - b.y);
				departing = [];
				rows.forEach((r, i) => r.leave(Math.min(i, 8) * 35));
			}
			// The rest close up once, when the last has faded: not row by row under the others.
			property var held: []
			function gone(row): void {
				held.push(row);
				if (--leaving > 0)
					return;
				var rows = held;
				held = [];
				rows.forEach(r => r.ListView.delayRemove = false);
			}
			spacing: 8
			model: Notifications.history
			onActivated: index => win.activate(Notifications.history.get(index).nid)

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

			// The heading is part of the first card's row, not a section: sections jump while the cards glide.
			delegate: Column {
				id: row
				required property int index
				// Roles, not `model`: that one is emptied while the row fades out.
				required property int nid
				required property string appName
				required property string summary
				required property string body
				required property int urgency
				required property string image
				required property string appIcon
				required property string desktopEntry
				required property var actions
				required property double time
				readonly property bool expandable: card.expandable
				property alias expanded: card.expanded
				property bool heads: true
				// A heading the row takes over waits for the row above to have gone.
				property bool headShown: true

				width: list.rowWidth
				transform: glide.shift
				onHeadsChanged: {
					if (!heads)
						headShown = false;
					else
						headWait.restart();
				}
				// The view tells of the row going only at its next layout.
				Timer {
					id: headWait
					interval: Theme.animFast
					onTriggered: row.takeHead()
				}
				function takeHead(): void {
					if (!heads || headShown || list.leaving > 0)
						return;
					headShown = true;
					headIn.restart();
				}
				Connections {
					target: list
					function onLeavingChanged(): void {
						row.takeHead();
					}
				}

				// Kept as it was while the row is on its way out.
				Binding on heads {
					when: row.index >= 0
					value: { Notifications.history.count; return row.index === 0 || Notifications.history.get(row.index - 1)?.appName !== row.appName; }
					restoreMode: Binding.RestoreNone
				}

				Glide {
					id: glide
					view: list
					active: win.settled
				}

				// One that comes while the center is open slides in, as a toast does.
				ListView.onAdd: enter.start()
				ParallelAnimation {
					id: enter
					NumberAnimation { target: row; property: "opacity"; from: 0; to: 1; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
					NumberAnimation { target: row; property: "x"; from: 60; to: 0; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
				}

				// Kept in its place till it has gone: then the rest glides up into it.
				ListView.onRemove: {
					enter.stop();
					row.ListView.delayRemove = true;
					list.leaving++;
					list.depart(row);
				}
				function leave(delay: int): void {
					fadeAway.delay = delay;
					fadeAway.start();
				}
				SequentialAnimation {
					id: fadeAway
					property int delay: 0
					PauseAnimation { duration: fadeAway.delay }
					ParallelAnimation {
						NumberAnimation { target: row; property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.OutQuad }
						NumberAnimation { target: row; property: "x"; to: 60; duration: Theme.animFast; easing.type: Easing.OutQuad }
					}
					onFinished: list.gone(row)
				}

				Item {
					id: group
					readonly property string section: row.appName
					readonly property int count: { Notifications.history.count; return Notifications.countOf(section); }

					visible: row.headShown
					width: parent.width
					height: 30
					// One that comes to a card already shown (its first gone) fades in.
					NumberAnimation {
						id: headIn
						target: group
						property: "opacity"
						from: 0
						to: 1
						duration: Theme.animNormal
						easing.type: Easing.BezierSpline
						easing.bezierCurve: Theme.easeOutQuint
					}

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

				NotificationCard {
					id: card
					width: parent.width
					nid: row.nid
					appName: row.appName
					summary: row.summary
					body: row.body
					urgency: row.urgency
					image: row.image
					appIcon: row.appIcon
					desktopEntry: row.desktopEntry
					actions: row.actions
					time: row.time
					isSelected: row.ListView.isCurrentItem

					HoverSelect {
						enabled: !list.dragging
						onSelected: list.currentIndex = row.index
					}
					onActivated: {
						list.currentIndex = row.index;
						win.activate(nid);
					}
					onDismissed: Notifications.dismiss(nid)
				}
			}

		}

		// Under the list, at the right, as the clipboard's (asks twice).
		TextButton {
			id: clearAll
			readonly property bool armed: clearConfirm.armed !== ""
			visible: list.showing
			Layout.alignment: Qt.AlignRight
			icon: armed ? "triangle-alert" : "list-x"
			text: armed ? (clearConfirm.byPointer ? "Click again to clear all" : "Shift+X again to clear all") : "Clear all"
			danger: armed
			onClicked: win.clearAll(true)
		}

		Item {
			visible: !list.showing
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
