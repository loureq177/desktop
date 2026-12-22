import ".."
import "../widgets"
import "../widgets/Input.js" as ListNav
import Quickshell.Widgets
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// Notifications grouped by app (newest app first, newest card first in each):
// Enter activates, X dismisses a card, the group's X dismisses its app, Tab toggles
// groups past maxPerApp (or expands a truncated card), Space expands a card, C clears all.
Drawer {
	id: win

	name: "notifications"
	// Down to the screen's bottom, as far above it as the toasts sit below the windows' top.
	tall: true

	readonly property int maxPerApp: 3
	readonly property int cardSpacing: 8
	readonly property int groupSpacing: 8
	readonly property int moreGap: 6
	readonly property int headerHeight: 30

	// Keep the drawer height steady while clearing so it slides shut without jumping to empty.
	property int closingHeight: 140
	property bool closeWhenCleared: false
	property bool suppressAnim: true
	property bool animateNewGroups: false
	property bool syncQueued: false
	property real targetContentHeight: 0
	property int selectedNid: 0
	property string selectedApp: ""

	// Latest grouped snapshots (appName -> array of row dicts) used to initialize new group delegates.
	property var groupSnapshots: ({})

	readonly property bool showing: groupsModel.count > 0
	contentHeight: showing ? Math.max(1, targetContentHeight) : closeWhenCleared ? closingHeight : 140

	ListModel {
		id: groupsModel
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

	function actionsEqual(existing: var, next: var): bool {
		var len = existing?.count !== undefined ? existing.count : (existing?.length || 0);
		if (len !== next.length)
			return false;
		for (var i = 0; i < len; i++) {
			var a = existing.get ? existing.get(i) : existing[i];
			if (a.identifier !== next[i].identifier || a.text !== next[i].text)
				return false;
		}
		return true;
	}

	function findGroupIndex(appName: string): int {
		for (var i = 0; i < groupsModel.count; i++) {
			if (groupsModel.get(i).appName === appName)
				return i;
		}
		return -1;
	}

	function visibleCards(): var {
		var out = [];
		for (var g = 0; g < groupRepeater.count; g++) {
			var gd = groupRepeater.itemAt(g);
			if (!gd || gd.leaving)
				continue;
			var limit = gd.expanded ? gd.itemsModel.count : win.maxPerApp;
			var seen = 0;
			for (var i = 0; i < gd.itemsModel.count; i++) {
				var it = gd.itemsModel.get(i);
				if (it.leaving)
					continue;
				if (seen < limit)
					out.push({ nid: it.nid, appName: gd.appName, group: gd, slotIndex: i });
				seen++;
			}
		}
		return out;
	}

	function findSelectedSlot(): var {
		if (selectedNid === 0)
			return null;
		for (var g = 0; g < groupRepeater.count; g++) {
			var gd = groupRepeater.itemAt(g);
			if (!gd || gd.leaving)
				continue;
			for (var i = 0; i < gd.itemsModel.count; i++) {
				var it = gd.itemsModel.get(i);
				if (!it.leaving && it.nid === selectedNid)
					return { group: gd, slot: gd.slotAt(i) };
			}
		}
		return null;
	}

	function syncSelection(preferredNid: int): void {
		var vis = visibleCards();
		if (vis.length === 0) {
			selectedNid = 0;
			selectedApp = "";
			return;
		}
		var target = preferredNid !== 0 ? preferredNid : selectedNid;
		for (var i = 0; i < vis.length; i++) {
			if (vis[i].nid === target) {
				selectedNid = vis[i].nid;
				selectedApp = vis[i].appName;
				return;
			}
		}
		selectedNid = vis[0].nid;
		selectedApp = vis[0].appName;
	}

	function pickNeighborBeforeDismiss(nid: int): int {
		var vis = visibleCards();
		for (var i = 0; i < vis.length; i++) {
			if (vis[i].nid === nid) {
				if (i + 1 < vis.length)
					return vis[i + 1].nid;
				if (i - 1 >= 0)
					return vis[i - 1].nid;
				return 0;
			}
		}
		return selectedNid;
	}

	function pickNeighborBeforeDismissApp(appName: string): int {
		var vis = visibleCards();
		var firstOther = 0;
		var passed = false;
		for (var i = 0; i < vis.length; i++) {
			if (vis[i].appName === appName) {
				passed = true;
			} else if (passed) {
				return vis[i].nid;
			} else {
				firstOther = vis[i].nid;
			}
		}
		return firstOther;
	}

	function revealSelected(): void {
		if (ListNav.picking || !win.visible)
			return;
		var found = findSelectedSlot();
		if (!found || !found.slot)
			return;
		var gd = found.group;
		var slot = found.slot;
		var slotTop = slot.mapToItem(flick.contentItem, 0, 0).y;
		var top = slot.liveIndex === 0 ? gd.y : slotTop;
		var bottom = slotTop + slot.targetHeight;
		var aim = scrolling.gliding ? scrolling.position() : flick.contentY;
		var viewH = flick.height;
		if (viewH <= 0)
			return;
		if (top < aim)
			scrolling.glideTo(top, Theme.animFast, false);
		else if (bottom > aim + viewH)
			scrolling.glideTo(bottom - viewH, Theme.animFast, false);
	}

	onSelectedNidChanged: {
		var found = findSelectedSlot();
		selectedApp = found ? found.group.appName : "";
		revealSelected();
	}

	function recalcTargetHeight(): void {
		var total = 0;
		for (var g = 0; g < groupRepeater.count; g++) {
			var gd = groupRepeater.itemAt(g);
			if (gd)
				total += gd.targetHeight;
		}
		targetContentHeight = total;
	}

	function queueSync(): void {
		if (syncQueued)
			return;
		syncQueued = true;
		Qt.callLater(() => win.syncAll(win.visible && !win.suppressAnim));
	}

	function purgeLeaving(): void {
		for (var g = groupsModel.count - 1; g >= 0; g--) {
			var gm = groupsModel.get(g);
			if (gm.leaving) {
				groupsModel.remove(g);
				continue;
			}
			var gd = groupRepeater.itemAt(g);
			if (gd)
				gd.purgeLeavingCards();
		}
		refreshGroupFlags();
		recalcTargetHeight();
	}

	function refreshGroupFlags(): void {
		var firstLiveSeen = false;
		var firstAnySeen = false;
		for (var g = 0; g < groupsModel.count; g++) {
			var gm = groupsModel.get(g);
			var isFirstLive = !gm.leaving && !firstLiveSeen;
			if (!gm.leaving)
				firstLiveSeen = true;
			var hasTopGap = firstAnySeen;
			firstAnySeen = true;
			if (gm.isFirstLive !== isFirstLive)
				groupsModel.setProperty(g, "isFirstLive", isFirstLive);
			if (gm.hasTopGap !== hasTopGap)
				groupsModel.setProperty(g, "hasTopGap", hasTopGap);
		}
	}

	function syncAll(animate: bool): void {
		syncQueued = false;
		var order = [];
		var byApp = {};
		var n = Notifications.history.count;
		for (var i = 0; i < n; i++) {
			var r = Notifications.history.get(i);
			var app = r.appName;
			if (!byApp[app]) {
				byApp[app] = [];
				order.push(app);
			}
			byApp[app].push({
				nid: r.nid,
				appName: app,
				summary: r.summary,
				body: r.body,
				urgency: r.urgency,
				image: r.image,
				appIcon: r.appIcon,
				desktopEntry: r.desktopEntry,
				actions: copyActions(r.actions),
				time: r.time
			});
		}
		groupSnapshots = byApp;

		// Track global stagger order across all newly-leaving visible cards (for Clear all / Group X).
		var leaveCursor = { count: 0 };

		// 1. Handle groups that no longer have any live notifications (top-to-bottom for stagger order).
		var removeGroups = [];
		for (var g = 0; g < groupsModel.count; g++) {
			var gm = groupsModel.get(g);
			if (byApp[gm.appName])
				continue;
			var gd = groupRepeater.itemAt(g);
			if (!animate || !gd) {
				removeGroups.push(g);
				continue;
			}
			if (!gm.leaving) {
				var headerDelay = Math.min(leaveCursor.count, 8) * 35;
				groupsModel.setProperty(g, "leaving", true);
				groupsModel.setProperty(g, "liveCount", 0);
				gd.syncItems([], true, leaveCursor);
				if (!gd.hasLeavingCards())
					removeGroups.push(g);
				else
					gd.startGroupLeave(headerDelay);
			}
		}
		for (var rg = removeGroups.length - 1; rg >= 0; rg--)
			groupsModel.remove(removeGroups[rg]);

		// 2. Insert, reorder, and update live groups.
		if (order.length > 0 && win.closeWhenCleared)
			win.closeWhenCleared = false;
		animateNewGroups = animate;
		var targetPos = 0;
		for (var k = 0; k < order.length; k++) {
			var appName = order[k];
			var rows = byApp[appName];
			var head = rows[0];
			// Keep already-leaving groups in place visually while live groups order cleanly.
			while (targetPos < groupsModel.count && groupsModel.get(targetPos).leaving)
				targetPos++;

			var cur = findGroupIndex(appName);
			if (cur < 0) {
				groupsModel.insert(targetPos, {
					appName: appName,
					desktopEntry: head.desktopEntry,
					appIcon: head.appIcon,
					liveCount: rows.length,
					expanded: false,
					leaving: false,
					isFirstLive: false,
					hasTopGap: targetPos > 0
				});
			} else {
				if (cur !== targetPos)
					groupsModel.move(cur, targetPos, 1);
				var existing = groupsModel.get(targetPos);
				if (existing.leaving)
					groupsModel.setProperty(targetPos, "leaving", false);
				if (existing.liveCount !== rows.length)
					groupsModel.setProperty(targetPos, "liveCount", rows.length);
				if (existing.desktopEntry !== head.desktopEntry)
					groupsModel.setProperty(targetPos, "desktopEntry", head.desktopEntry);
				if (existing.appIcon !== head.appIcon)
					groupsModel.setProperty(targetPos, "appIcon", head.appIcon);
				// Sync items before collapsing expanded so dismissed rows past maxPerApp still animate out.
				var liveGd = groupRepeater.itemAt(targetPos);
				if (liveGd)
					liveGd.syncItems(rows, animate, leaveCursor);
				if (rows.length <= win.maxPerApp && existing.expanded)
					groupsModel.setProperty(targetPos, "expanded", false);
			}
			targetPos++;
		}
		animateNewGroups = false;

		refreshGroupFlags();
		recalcTargetHeight();
		syncSelection(0);

		if (win.closeWhenCleared && Notifications.history.count === 0 && groupsModel.count === 0)
			Panels.close("notifications");
	}

	function finishGroupLeave(appName: string): void {
		if (Notifications.history.count > 0 && win.closeWhenCleared)
			win.closeWhenCleared = false;
		if (win.closeWhenCleared && Notifications.history.count === 0) {
			// Hold all groups in place while Clear all staggers out so lower groups never jump up mid-fade.
			for (var i = 0; i < groupRepeater.count; i++) {
				var gd = groupRepeater.itemAt(i);
				if (gd && !gd.collapseStarted)
					return;
			}
			Panels.close("notifications");
			return;
		}
		var idx = findGroupIndex(appName);
		if (idx >= 0 && groupsModel.get(idx).leaving)
			groupsModel.remove(idx);
		refreshGroupFlags();
		recalcTargetHeight();
		if (win.closeWhenCleared && Notifications.history.count === 0 && groupsModel.count === 0)
			Panels.close("notifications");
	}

	function toggleApp(appName: string): void {
		var idx = findGroupIndex(appName);
		if (idx < 0)
			return;
		var gm = groupsModel.get(idx);
		if (gm.leaving || gm.liveCount <= win.maxPerApp)
			return;
		var nextExpanded = !gm.expanded;
		groupsModel.setProperty(idx, "expanded", nextExpanded);
		var gd = groupRepeater.itemAt(idx);
		if (!nextExpanded && gd) {
			// If selection was on a card that just folded away, land on the last still-visible card of this group.
			var lastShownNid = 0;
			var selHidden = false;
			var seen = 0;
			for (var i = 0; i < gd.itemsModel.count; i++) {
				var it = gd.itemsModel.get(i);
				if (it.leaving)
					continue;
				if (seen < win.maxPerApp)
					lastShownNid = it.nid;
				else if (it.nid === selectedNid)
					selHidden = true;
				seen++;
			}
			if (selHidden && lastShownNid !== 0)
				selectedNid = lastShownNid;
		}
		recalcTargetHeight();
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
		syncAll(false);
		suppressAnim = false;
	}

	onVisibleChanged: {
		if (!visible)
			purgeLeaving();
	}

	onOpened: {
		closeWhenCleared = false;
		suppressAnim = true;
		purgeLeaving();
		for (var g = 0; g < groupsModel.count; g++)
			groupsModel.setProperty(g, "expanded", false);
		syncAll(false);
		scrolling.stop();
		flick.contentY = 0;
		var vis = visibleCards();
		selectedNid = vis.length > 0 ? vis[0].nid : 0;
		selectedApp = vis.length > 0 ? vis[0].appName : "";
		suppressAnim = false;
		keyScope.forceActiveFocus();
	}

	function activate(nid: int): void {
		Notifications.activate(nid);
	}

	function dismissCard(nid: int): void {
		var nextNid = nid === selectedNid ? pickNeighborBeforeDismiss(nid) : selectedNid;
		if (Notifications.history.count <= 1) {
			closingHeight = Math.max(140, flick.contentHeight);
			closeWhenCleared = true;
		}
		if (nextNid !== selectedNid)
			ListNav.pick(() => { selectedNid = nextNid; });
		Notifications.dismiss(nid);
	}

	function dismissGroup(appName: string, groupCount: int): void {
		var nextNid = appName === selectedApp ? pickNeighborBeforeDismissApp(appName) : selectedNid;
		if (Notifications.history.count - groupCount <= 0) {
			closingHeight = Math.max(140, flick.contentHeight);
			closeWhenCleared = true;
		}
		if (nextNid !== selectedNid)
			ListNav.pick(() => { selectedNid = nextNid; });
		Notifications.dismissApp(appName);
	}

	function clearAll(): void {
		closingHeight = Math.max(140, flick.contentHeight);
		closeWhenCleared = true;
		Notifications.clear();
	}

	FocusScope {
		id: keyScope
		anchors.fill: parent
		focus: true

		Keys.onPressed: event => {
			if (event.isAutoRepeat)
				return;
			var vis = win.visibleCards();
			if (vis.length === 0)
				return;

			var curIdx = 0;
			for (var i = 0; i < vis.length; i++) {
				if (vis[i].nid === win.selectedNid) {
					curIdx = i;
					break;
				}
			}
			var nextIdx = ListNav.step(event, vis.length, curIdx);
			if (nextIdx >= 0) {
				win.selectedNid = vis[nextIdx].nid;
				event.accepted = true;
				return;
			}
			if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
				win.activate(vis[curIdx].nid);
				event.accepted = true;
			} else if (event.key === Qt.Key_C) {
				win.clearAll();
				event.accepted = true;
			} else if (event.key === Qt.Key_X || event.key === Qt.Key_Delete) {
				win.dismissCard(vis[curIdx].nid);
				event.accepted = true;
			} else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
				var entry = vis[curIdx];
				if (entry.group.liveCount > win.maxPerApp) {
					win.toggleApp(entry.appName);
				} else {
					var selSlot = entry.group.slotAt(entry.slotIndex);
					if (selSlot?.expandable)
						selSlot.cardExpanded = !selSlot.cardExpanded;
				}
				event.accepted = true;
			} else if (event.key === Qt.Key_Space) {
				var found = win.findSelectedSlot();
				if (found?.slot?.expandable)
					found.slot.cardExpanded = !found.slot.cardExpanded;
				event.accepted = true;
			}
		}

		// Extend Flickable 10px into Drawer's right padding gutter so ThinScrollBar never steals width from cards.
		Flickable {
			id: flick
			visible: win.showing
			x: 0
			y: 0
			width: parent.width + 10
			height: parent.height
			clip: true
			contentWidth: parent.width
			contentHeight: groupsCol.height

			function clampScroll(): void {
				if (dragging || flicking)
					return;
				var maxY = Math.max(0, contentHeight - height);
				if (contentY > maxY) {
					scrolling.stop();
					contentY = maxY;
				}
			}
			onContentHeightChanged: clampScroll()
			onHeightChanged: clampScroll()

			ScrollBar.vertical: ThinScrollBar {}

			WheelScroll {
				id: scrolling
				flickable: flick
			}

			Column {
				id: groupsCol
				// Constant width (= Theme.toastWidth) regardless of scrollbar visibility so text never reflows.
				width: keyScope.width
				spacing: 0

				Repeater {
					id: groupRepeater
					model: groupsModel

					delegate: Item {
						id: groupDelegate

						required property int index
						required property string appName
						required property string desktopEntry
						required property string appIcon
						required property int liveCount
						required property bool expanded
						required property bool leaving
						required property bool isFirstLive
						required property bool hasTopGap

						property bool ready: false
						property bool collapsing: false
						property bool collapseStarted: false
						property real cardsTargetHeight: 0

						readonly property ListModel itemsModel: ListModel {}

						readonly property bool moreShown: !leaving && liveCount > win.maxPerApp
						readonly property int hiddenCount: Math.max(0, liveCount - win.maxPerApp)
						readonly property real topGapHeight: hasTopGap ? win.groupSpacing : 0
						readonly property real moreTargetHeight: moreShown ? (win.moreGap + Theme.controlHeightSmall) : 0
						readonly property real fullTargetHeight: topGapHeight + win.headerHeight + cardsTargetHeight + moreTargetHeight
						readonly property real targetHeight: collapsing ? 0 : fullTargetHeight

						width: groupsCol.width
						height: collapsing ? 0 : groupContent.implicitHeight
						clip: collapsing || height < groupContent.implicitHeight - 0.5

						Behavior on height {
							enabled: groupDelegate.ready && win.visible && !win.suppressAnim && groupDelegate.collapsing
							NumberAnimation {
								duration: Theme.animFast
								easing.type: Easing.OutCubic
							}
						}

						onTargetHeightChanged: win.recalcTargetHeight()
						Component.onDestruction: win.recalcTargetHeight()

						onLeavingChanged: {
							if (!leaving) {
								groupLeaveFade.stop();
								groupCollapseTimer.stop();
								collapsing = false;
								collapseStarted = false;
								groupHeader.opacity = 1;
								groupHeader.x = 0;
							}
						}

						function slotAt(i: int): var {
							return cardRepeater.itemAt(i);
						}

						function recalcCardsTarget(): void {
							var sum = 0;
							for (var i = 0; i < cardRepeater.count; i++) {
								var s = cardRepeater.itemAt(i);
								if (s)
									sum += s.targetHeight;
							}
							cardsTargetHeight = sum;
						}

						function hasLeavingCards(): bool {
							for (var i = 0; i < itemsModel.count; i++) {
								if (itemsModel.get(i).leaving)
									return true;
							}
							return false;
						}

						function purgeLeavingCards(): void {
							for (var i = itemsModel.count - 1; i >= 0; i--) {
								if (itemsModel.get(i).leaving)
									itemsModel.remove(i);
							}
							collapseStarted = false;
							recomputeLiveIndices();
							recalcCardsTarget();
						}

						function recomputeLiveIndices(): void {
							var idx = 0;
							for (var i = 0; i < itemsModel.count; i++) {
								var it = itemsModel.get(i);
								var nextIdx = it.leaving ? -1 : idx++;
								if (it.liveIndex !== nextIdx)
									itemsModel.setProperty(i, "liveIndex", nextIdx);
							}
						}

						function syncItems(rows: var, animate: bool, leaveCursor: var): void {
							var wantIds = {};
							for (var w = 0; w < rows.length; w++)
								wantIds[rows[w].nid] = true;

							// 1. Mark removed items as leaving (if visible) or drop them immediately (if hidden/off-screen).
							var newlyLeaving = [];
							for (var j = itemsModel.count - 1; j >= 0; j--) {
								var cur = itemsModel.get(j);
								if (wantIds[cur.nid])
									continue;
								if (cur.leaving)
									continue;
								var wasShown = cur.liveIndex >= 0 && (cur.liveIndex < win.maxPerApp || groupDelegate.expanded);
								if (!animate || !wasShown) {
									itemsModel.remove(j);
								} else {
									newlyLeaving.unshift(j);
								}
							}
							for (var l = 0; l < newlyLeaving.length; l++) {
								var li = newlyLeaving[l];
								var delay = Math.min(leaveCursor.count, 8) * 35;
								leaveCursor.count++;
								itemsModel.setProperty(li, "liveIndex", -1);
								itemsModel.setProperty(li, "leaveDelay", delay);
								itemsModel.setProperty(li, "leaveDone", false);
								itemsModel.setProperty(li, "leaving", true);
							}

							// 2. Insert, reorder, and minimally update live items in place.
							var pos = 0;
							for (var k = 0; k < rows.length; k++) {
								var r = rows[k];
								while (pos < itemsModel.count && itemsModel.get(pos).leaving)
									pos++;
								var found = -1;
								for (var m = pos; m < itemsModel.count; m++) {
									if (itemsModel.get(m).nid === r.nid) {
										found = m;
										break;
									}
								}
								if (found < 0) {
									itemsModel.insert(pos, {
										nid: r.nid,
										appName: r.appName,
										summary: r.summary,
										body: r.body,
										urgency: r.urgency,
										image: r.image,
										appIcon: r.appIcon,
										desktopEntry: r.desktopEntry,
										actions: r.actions,
										time: r.time,
										liveIndex: k,
										leaving: false,
										leaveDelay: 0,
										leaveDone: false,
										entering: animate && (k < win.maxPerApp || groupDelegate.expanded)
									});
								} else {
									if (found !== pos)
										itemsModel.move(found, pos, 1);
									var ex = itemsModel.get(pos);
									if (ex.summary !== r.summary)
										itemsModel.setProperty(pos, "summary", r.summary);
									if (ex.body !== r.body)
										itemsModel.setProperty(pos, "body", r.body);
									if (ex.urgency !== r.urgency)
										itemsModel.setProperty(pos, "urgency", r.urgency);
									if (ex.image !== r.image)
										itemsModel.setProperty(pos, "image", r.image);
									if (ex.appIcon !== r.appIcon)
										itemsModel.setProperty(pos, "appIcon", r.appIcon);
									if (ex.desktopEntry !== r.desktopEntry)
										itemsModel.setProperty(pos, "desktopEntry", r.desktopEntry);
									if (ex.time !== r.time)
										itemsModel.setProperty(pos, "time", r.time);
									if (!win.actionsEqual(ex.actions, r.actions))
										itemsModel.setProperty(pos, "actions", r.actions);
									if (ex.leaving)
										itemsModel.setProperty(pos, "leaving", false);
								}
								pos++;
							}

							recomputeLiveIndices();
							recalcCardsTarget();
						}

						function startGroupLeave(delay: int): void {
							groupLeaveFade.delay = delay;
							groupLeaveFade.start();
							checkGroupLeaveDone();
						}

						function checkGroupLeaveDone(): void {
							if (!groupDelegate.leaving || collapseStarted)
								return;
							for (var i = 0; i < itemsModel.count; i++) {
								if (!itemsModel.get(i).leaveDone)
									return;
							}
							collapseStarted = true;
							if (win.closeWhenCleared) {
								win.finishGroupLeave(groupDelegate.appName);
							} else {
								groupDelegate.collapsing = true;
								groupCollapseTimer.restart();
							}
						}

						function finishCardLeave(nid: int): void {
							if (groupDelegate.leaving) {
								for (var j = 0; j < itemsModel.count; j++) {
									if (itemsModel.get(j).nid === nid) {
										itemsModel.setProperty(j, "leaveDone", true);
										break;
									}
								}
								checkGroupLeaveDone();
								return;
							}
							for (var i = 0; i < itemsModel.count; i++) {
								if (itemsModel.get(i).nid === nid && itemsModel.get(i).leaving) {
									itemsModel.remove(i);
									break;
								}
							}
							recomputeLiveIndices();
							recalcCardsTarget();
						}

						SequentialAnimation {
							id: groupLeaveFade
							property int delay: 0
							PauseAnimation { duration: groupLeaveFade.delay }
							ParallelAnimation {
								NumberAnimation { target: groupHeader; property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.OutQuad }
								NumberAnimation { target: groupHeader; property: "x"; to: 60; duration: Theme.animFast; easing.type: Easing.OutQuad }
							}
						}

						Timer {
							id: groupCollapseTimer
							interval: Theme.animFast
							onTriggered: win.finishGroupLeave(groupDelegate.appName)
						}

						Component.onCompleted: {
							var snap = win.groupSnapshots[groupDelegate.appName];
							if (snap && itemsModel.count === 0)
								syncItems(snap, win.animateNewGroups, { count: 0 });
							Qt.callLater(() => {
								groupDelegate.ready = true;
								groupDelegate.recalcCardsTarget();
							});
						}

						Column {
							id: groupContent
							width: parent.width
							spacing: 0

							Item {
								width: 1
								height: groupDelegate.topGapHeight

								Behavior on height {
									enabled: groupDelegate.ready && win.visible && !win.suppressAnim
									NumberAnimation {
										duration: Theme.animFast
										easing.type: Easing.OutCubic
									}
								}
							}

							// Group header lives outside individual card delegates so dismissing card #0 never moves it.
							Item {
								id: groupHeader
								width: parent.width
								height: win.headerHeight

								RowLayout {
									anchors.fill: parent
									anchors.bottomMargin: 4
									anchors.rightMargin: Theme.notifPadH - 5
									spacing: 8

									IconImage {
										readonly property string path: Notifications.appIconFor(groupDelegate.desktopEntry, groupDelegate.appName, groupDelegate.appIcon)
										visible: path !== ""
										implicitSize: 16
										source: path
										asynchronous: true
									}

									StyledText {
										Layout.fillWidth: true
										text: (groupDelegate.appName || "Other").toUpperCase()
										font.pixelSize: Theme.fontSizeTiny
										font.bold: true
										font.letterSpacing: 1
										color: Theme.textDim
										elide: Text.ElideRight
									}

									TextButton {
										visible: groupDelegate.isFirstLive || (win.closeWhenCleared && groupDelegate.index === 0)
										Layout.rightMargin: 12
										implicitHeight: Theme.controlHeightSmall
										hitPadding: 6
										icon: "list-x"
										text: "Clear all"
										key: "C"
										onClicked: win.clearAll()
									}

									StyledText {
										visible: groupDelegate.liveCount > 1
										text: groupDelegate.liveCount
										tabular: true
										font.pixelSize: Theme.fontSizeTiny
										color: Theme.textMuted
									}

									IconButton {
										implicitWidth: Theme.controlHeightSmall
										implicitHeight: Theme.controlHeightSmall
										hitPadding: 6
										icon: "x"
										iconSize: 14
										outlined: false
										onClicked: win.dismissGroup(groupDelegate.appName, groupDelegate.liveCount)
									}
								}
							}

							Column {
								id: cardsCol
								width: parent.width
								spacing: 0

								Repeater {
									id: cardRepeater
									model: groupDelegate.itemsModel

									delegate: Item {
										id: slot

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
										required property int liveIndex
										required property bool leaving
										required property int leaveDelay
										required property bool entering

										readonly property bool expandable: card.expandable
										property alias cardExpanded: card.expanded

										property bool ready: false
										property bool enterStarted: false
										property bool collapsedAfterLeave: false
										property int lastLiveIndex: liveIndex >= 0 ? liveIndex : 0
										property int leavingTopGap: 0

										onLiveIndexChanged: {
											if (liveIndex >= 0)
												lastLiveIndex = liveIndex;
										}

										readonly property bool shown: leaving ? !collapsedAfterLeave : (liveIndex >= 0 && (liveIndex < win.maxPerApp || groupDelegate.expanded))
										readonly property int topGap: leaving ? leavingTopGap : (liveIndex > 0 ? win.cardSpacing : 0)
										readonly property real fullHeight: card.implicitHeight + topGap
										readonly property real targetHeight: shown ? fullHeight : 0

										width: cardsCol.width
										height: (entering && !enterStarted) ? 0 : targetHeight
										opacity: leaving ? 1 : (shown ? 1 : 0)
										clip: height < fullHeight - 0.5
										visible: height > 0.5 || shown

										Behavior on height {
											enabled: slot.ready && win.visible && !win.suppressAnim
											NumberAnimation {
												duration: slot.collapsedAfterLeave ? Theme.animFast : Theme.animNormal
												easing.type: slot.collapsedAfterLeave ? Easing.OutCubic : Easing.BezierSpline
												easing.bezierCurve: Theme.easeOutQuint
											}
										}

										Behavior on opacity {
											enabled: slot.ready && win.visible && !win.suppressAnim
											NumberAnimation {
												duration: Theme.animNormal
												easing.type: Easing.OutCubic
											}
										}

										onTargetHeightChanged: groupDelegate.recalcCardsTarget()
										Component.onDestruction: groupDelegate.recalcCardsTarget()

										onLeavingChanged: {
											if (!leaving) {
												leaveAnim.stop();
												collapsedAfterLeave = false;
												card.opacity = 1;
												card.x = 0;
												return;
											}
											leavingTopGap = lastLiveIndex > 0 ? win.cardSpacing : 0;
											enterAnim.stop();
											leaveAnim.start();
										}

										Component.onCompleted: {
											if (slot.entering && win.visible && !win.suppressAnim) {
												card.x = 40;
												card.opacity = 0;
												Qt.callLater(() => {
													slot.ready = true;
													slot.enterStarted = true;
													enterAnim.start();
													groupDelegate.recalcCardsTarget();
												});
											} else {
												Qt.callLater(() => {
													slot.ready = true;
													groupDelegate.recalcCardsTarget();
												});
											}
										}

										ParallelAnimation {
											id: enterAnim
											NumberAnimation { target: card; property: "opacity"; to: 1; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
											NumberAnimation { target: card; property: "x"; to: 0; duration: Theme.animNormal; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOutQuint }
										}

										SequentialAnimation {
											id: leaveAnim
											PauseAnimation { duration: slot.leaveDelay }
											ParallelAnimation {
												NumberAnimation { target: card; property: "opacity"; to: 0; duration: Theme.animFast; easing.type: Easing.OutQuad }
												NumberAnimation { target: card; property: "x"; to: 60; duration: Theme.animFast; easing.type: Easing.OutQuad }
											}
											ScriptAction {
												script: {
													if (!groupDelegate.leaving && !win.closeWhenCleared)
														slot.collapsedAfterLeave = true;
												}
											}
											PauseAnimation { duration: (!groupDelegate.leaving && !win.closeWhenCleared) ? Theme.animFast : 0 }
											onFinished: groupDelegate.finishCardLeave(slot.nid)
										}

										NotificationCard {
											id: card
											width: slot.width
											// Rides smoothly upward/downward inside the clipped slot during accordion collapse/expand.
											y: slot.height - card.implicitHeight
											nid: slot.nid
											appName: slot.appName
											summary: slot.summary
											body: slot.body
											urgency: slot.urgency
											image: slot.image
											appIcon: slot.appIcon
											desktopEntry: slot.desktopEntry
											actions: slot.actions
											time: slot.time
											isSelected: win.selectedNid === slot.nid && !slot.leaving

											HoverSelect {
												enabled: !flick.dragging && !slot.leaving && slot.shown
												onSelected: win.selectedNid = slot.nid
											}
											onActivated: {
												win.selectedNid = slot.nid;
												win.activate(nid);
											}
											onDismissed: win.dismissCard(nid)
										}
									}
								}
							}

							Item {
								id: moreSlot
								width: parent.width
								height: groupDelegate.moreTargetHeight
								opacity: groupDelegate.moreShown ? 1 : 0
								clip: height < win.moreGap + Theme.controlHeightSmall - 0.5
								visible: height > 0.5 || opacity > 0.01

								Behavior on height {
									enabled: groupDelegate.ready && win.visible && !win.suppressAnim
									NumberAnimation {
										duration: Theme.animFast
										easing.type: Easing.OutCubic
									}
								}

								Behavior on opacity {
									enabled: groupDelegate.ready && win.visible && !win.suppressAnim
									NumberAnimation {
										duration: Theme.animFast
										easing.type: Easing.OutCubic
									}
								}

								TextButton {
									id: moreBtn
									anchors.horizontalCenter: parent.horizontalCenter
									y: win.moreGap
									implicitHeight: Theme.controlHeightSmall
									hitPadding: 6
									subtle: true
									outlined: false
									key: groupDelegate.appName === win.selectedApp ? "Tab" : ""
									text: groupDelegate.expanded ? "Show less" : ("Show " + groupDelegate.hiddenCount + " more")
									onClicked: win.toggleApp(groupDelegate.appName)
								}
							}
						}
					}
				}
			}
		}

		Item {
			visible: !win.showing && !win.closeWhenCleared
			anchors.fill: parent

			EmptyState {
				anchors.centerIn: parent
				icon: "bell"
				text: "No notifications"
			}
		}
	}
}
