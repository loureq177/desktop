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
	// Down to the screen's bottom, as far above it as the toasts sit below the windows' top.
	tall: true
	// The list; keep its height locked while sliding shut after clearing so the card doesn't jump.
	property int closingHeight: 140
	contentHeight: list.showing ? list.contentHeight : closeWhenCleared ? closingHeight : 140

	// Collapse any app group past this many rows until the user expands it.
	readonly property int maxPerApp: 3
	property var expandedApps: ({})
	property bool suppressAnim: true
	property bool syncQueued: false

	ListModel {
		id: visibleModel
	}

	function copyActions(src: var): var {
		var out = [];
		if (!src)
			return out;
		var len = src.count !== undefined ? src.count : (src.length || 0);
		for (var i = 0; i < len; i++) {
			var a = src.get ? src.get(i) : src[i];
			out.push({ identifier: a.identifier, text: a.text });
		}
		return out;
	}

	function queueSync(): void {
		if (syncQueued)
			return;
		syncQueued = true;
		Qt.callLater(win.syncVisible);
	}

	function syncVisible(): void {
		syncQueued = false;
		var seen = {};
		var want = [];
		var wantIds = {};
		var n = Notifications.history.count;
		for (var i = 0; i < n; i++) {
			var r = Notifications.history.get(i);
			var app = r.appName;
			var idx = seen[app] || 0;
			seen[app] = idx + 1;
			var expanded = !!expandedApps[app];
			if (!expanded && idx >= maxPerApp)
				continue;
			var lastShown = expanded ? (idx === r.groupCount - 1) : (idx === Math.min(r.groupCount, maxPerApp) - 1);
			wantIds[r.nid] = true;
			want.push({
				nid: r.nid,
				appName: app,
				summary: r.summary,
				body: r.body,
				image: r.image,
				appIcon: r.appIcon,
				desktopEntry: r.desktopEntry,
				actions: copyActions(r.actions),
				time: r.time,
				groupHead: r.groupHead,
				groupCount: r.groupCount,
				hiddenCount: (!expanded && lastShown && r.groupCount > maxPerApp) ? (r.groupCount - maxPerApp) : 0,
				canCollapse: expanded && lastShown && r.groupCount > maxPerApp
			});
		}
		for (var j = visibleModel.count - 1; j >= 0; j--) {
			if (!wantIds[visibleModel.get(j).nid])
				visibleModel.remove(j);
		}
		for (var k = 0; k < want.length; k++) {
			var target = want[k];
			var cur = -1;
			for (var m = k; m < visibleModel.count; m++) {
				if (visibleModel.get(m).nid === target.nid) {
					cur = m;
					break;
				}
			}
			if (cur < 0) {
				visibleModel.insert(k, target);
			} else {
				if (cur !== k)
					visibleModel.move(cur, k, 1);
				visibleModel.set(k, target);
			}
		}
	}

	function toggleApp(appName: string): void {
		var collapsing = !!expandedApps[appName];
		var next = Object.assign({}, expandedApps);
		if (collapsing)
			delete next[appName];
		else
			next[appName] = true;
		expandedApps = next;
		suppressAnim = true;
		syncVisible();
		if (collapsing) {
			var lastOfApp = -1;
			for (var i = 0; i < visibleModel.count; i++) {
				if (visibleModel.get(i).appName === appName)
					lastOfApp = i;
			}
			if (lastOfApp >= 0 && (list.currentIndex >= visibleModel.count || visibleModel.get(list.currentIndex)?.appName !== appName))
				list.currentIndex = lastOfApp;
		}
		suppressAnim = false;
	}

	Connections {
		target: Notifications.history
		function onRowsInserted(): void { win.queueSync(); }
		function onRowsRemoved(): void { win.queueSync(); }
		function onRowsMoved(): void { win.queueSync(); }
		function onDataChanged(): void { win.queueSync(); }
		function onModelReset(): void { win.queueSync(); }
	}

	Component.onCompleted: {
		syncVisible();
		suppressAnim = false;
	}

	// When an action empties the list, let the cards finish fading out first, then close the drawer.
	property bool closeWhenCleared: false

	onOpened: {
		closeWhenCleared = false;
		expandedApps = ({});
		suppressAnim = true;
		syncVisible();
		suppressAnim = false;
		list.currentIndex = 0;
		list.forceActiveFocus();
	}

	// What the notification leads to takes the place of the center (activate closes the panel first).
	function activate(nid): void {
		Notifications.activate(nid);
	}

	function dismissOrClose(remaining: int, action: var): void {
		if (remaining <= 0) {
			closingHeight = Math.max(140, list.contentHeight);
			closeWhenCleared = true;
		}
		action();
	}

	// Clear the list first so the cards visibly fade out, then close once the last one is gone.
	function clearAll(): void {
		dismissOrClose(0, () => Notifications.clear());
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
				if (win.closeWhenCleared && Notifications.history.count === 0)
					Panels.close("notifications");
			}
			spacing: 8
			model: visibleModel
			onActivated: index => {
				var item = visibleModel.get(index);
				if (item)
					win.activate(item.nid);
			}

			Keys.onPressed: event => {
				if (event.isAutoRepeat || count === 0)
					return;
				if (event.key === Qt.Key_C) {
					win.clearAll();
					event.accepted = true;
				} else if (event.key === Qt.Key_X || event.key === Qt.Key_Delete) {
					var item = currentIndex >= 0 ? visibleModel.get(currentIndex) : null;
					if (item)
						win.dismissOrClose(Notifications.history.count - 1, () => Notifications.dismiss(item.nid));
					event.accepted = true;
				} else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
					var cur = currentIndex >= 0 ? visibleModel.get(currentIndex) : null;
					if (cur && cur.groupCount > win.maxPerApp)
						win.toggleApp(cur.appName);
					else if (currentItem?.expandable)
						currentItem.expanded = !currentItem.expanded;
					event.accepted = true;
				} else if (event.key === Qt.Key_Space) {
					if (currentItem?.expandable)
						currentItem.expanded = !currentItem.expanded;
					event.accepted = true;
				}
			}

			// The heading is part of the first card's row, not a section.
			delegate: Column {
				id: row
				required property int index
				// Roles, not `model`: that one is emptied while the row fades out.
				required property int nid
				required property string appName
				required property string summary
				required property string body
				required property string image
				required property string appIcon
				required property string desktopEntry
				required property var actions
				required property double time
				required property bool groupHead
				required property int groupCount
				required property int hiddenCount
				required property bool canCollapse
				readonly property bool expandable: card.expandable
				property alias expanded: card.expanded
				property bool heads: true
				// A heading the row takes over waits for the row above to have gone.
				property bool headShown: true

				width: list.rowWidth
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
					value: row.groupHead
					restoreMode: Binding.RestoreNone
				}

				// One that comes while the center is open slides in, as a toast does.
				ListView.onAdd: {
					if (!win.suppressAnim && win.visible)
						enter.start();
				}
				ParallelAnimation {
					id: enter
					NumberAnimation { target: row; property: "opacity"; from: 0; to: 1; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
					NumberAnimation { target: row; property: "x"; from: 60; to: 0; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
				}

				// Kept in its place till it has gone: then the rest closes up. Skip off-screen clears and group toggles.
				ListView.onRemove: {
					enter.stop();
					if (!win.visible || win.suppressAnim)
						return;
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
					readonly property int count: row.groupCount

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
						anchors.rightMargin: Theme.notifPadH - 5
						spacing: 8

						IconImage {
							readonly property string path: Notifications.appIconFor(row.desktopEntry, row.appName, row.appIcon)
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
							color: Theme.textDim
							elide: Text.ElideRight
						}

						// In the first heading: one click or C, no asking.
						TextButton {
							visible: row.index === 0
							Layout.rightMargin: 12
							implicitHeight: Theme.controlHeightSmall
							icon: "list-x"
							text: "Clear all"
							key: "C"
							onClicked: win.clearAll()
						}

						StyledText {
							visible: group.count > 1
							text: group.count
							tabular: true
							font.pixelSize: Theme.fontSizeTiny
							color: Theme.textMuted
						}

						IconButton {
							implicitWidth: Theme.controlHeightSmall
							implicitHeight: Theme.controlHeightSmall
							icon: "x"
							iconSize: 14
							outlined: false
							onClicked: win.dismissOrClose(Notifications.history.count - group.count, () => Notifications.dismissApp(group.section))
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
					onDismissed: win.dismissOrClose(Notifications.history.count - 1, () => Notifications.dismiss(nid))
				}

				Item {
					width: 1
					height: 6
					visible: moreBtn.visible
				}

				TextButton {
					id: moreBtn
					readonly property bool activeGroup: list.currentIndex >= 0 && visibleModel.get(list.currentIndex)?.appName === row.appName
					visible: row.hiddenCount > 0 || row.canCollapse
					anchors.horizontalCenter: parent.horizontalCenter
					implicitHeight: Theme.controlHeightSmall
					subtle: true
					outlined: false
					key: activeGroup ? "Tab" : ""
					text: row.hiddenCount > 0 ? ("Show " + row.hiddenCount + " more") : "Show less"
					onClicked: win.toggleApp(row.appName)
				}
			}

		}

		Item {
			visible: !list.showing && !win.closeWhenCleared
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
