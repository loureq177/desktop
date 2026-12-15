pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.Notifications
import QtQuick

// `history` for the center and `toasts` for popups, newest first; a row copies
// the notification, so it outlives the app closing it.
Singleton {
	id: root

	// Non-critical notifications suppressed while Modes.quiet; flushed when quiet ends if still alive.
	property var heldDuringQuiet: []
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickshell"
	// Emitted just before a toast is removed for overflow so the toast view can sink it away.
	signal toastOverflowed(int nid)

	// The center outlives a restart too: its rows kept in the state dir. A reload keeps the
	// live notifications (keepOnReload), which take over their saved rows in place; the rest
	// come back as text, under ids of their own (negative, the app's are gone), without actions.
	property bool restored: false
	// The saved id of a row -> the id it has until its notification comes back.
	property var restoredIds: ({})
	function saveHistory(): void {
		var rows = [];
		for (var i = 0; i < root.history.count; i++) {
			var r = root.history.get(i);
			rows.push({
				nid: r.nid, appName: r.appName, rawApp: r.rawApp, desktopEntry: r.desktopEntry,
				summary: r.summary, body: r.body, urgency: r.urgency, appIcon: r.appIcon, time: r.time,
				// A picture sent with the notification is gone with its app.
				image: r.image.startsWith("image://qsimage/") ? "" : r.image
			});
		}
		historyFile.setText(JSON.stringify(rows));
	}
	function restoreHistory(): void {
		if (root.restored)
			return;
		root.restored = true;
		var saved = [];
		try {
			saved = JSON.parse(historyFile.text());
		} catch (e) {}
		for (var i = 0; i < Math.min(saved.length, root.historyLimit); i++) {
			var r = saved[i];
			var row = root.row({ id: -(i + 1), appName: r.rawApp, desktopEntry: r.desktopEntry, summary: r.summary, body: r.body,
				urgency: r.urgency, image: r.image, appIcon: r.appIcon, actions: [], expireTimeout: 0 }, r.time);
			// Named as the app showed it when it was saved: no lookup of a name that may have changed.
			row.appName = r.appName;
			root.history.append(root.withoutAppTitle(row));
			if (r.nid > 0)
				root.restoredIds[r.nid] = -(i + 1);
		}
		root.syncGroups();
	}
	Timer {
		id: historySave
		interval: 300
		onTriggered: root.saveHistory()
	}
	FileView {
		id: historyFile
		path: root.stateDir + "/notifications.json"
		blockLoading: true
		printErrors: false
	}
	Component.onCompleted: root.restoreHistory()

	// Observe Modes.quiet / Modes.sharing: flush held notifications when quiet ends, clear toasts on share.
	Connections {
		target: Modes
		function onQuietChanged() {
			if (!Modes.quiet && Panels.active === "" && root.heldDuringQuiet.length > 0)
				root.flushHeld();
		}
		function onSharingChanged() {
			for (var i = root.toasts.count - 1; Modes.sharing && i >= 0; i--) {
				if (root.toasts.get(i).urgency !== NotificationUrgency.Critical)
					root.toasts.remove(i);
			}
		}
	}

	readonly property ListModel history: ListModel {}
	readonly property ListModel toasts: ListModel {}
	readonly property int historyLimit: 100
	readonly property int maxToasts: 4
	readonly property int toastTimeoutMs: 8000

	// Milliseconds since the epoch: far past what an int holds.
	property double lastSoundAt: 0
	property var pendingUpdates: ({})
	// nid -> RetainableLock, see keepImage().
	property var imageLocks: ({})

	// Exact origin hostname for a web-app special (from apply-apps `host` or its URL in `exe`).
	function specialHost(sp): string {
		if (sp.host)
			return String(sp.host).toLowerCase();
		var m = /https?:\/\/([^\/\s'"]+)/i.exec(sp.exe || "");
		return m ? m[1].toLowerCase() : "";
	}

	// Human-readable app name: resolves reverse-DNS ids (com.mitchellh.ghostty -> Ghostty)
	// and groups browser web-app notifications under their special app by exact origin host
	// (web.whatsapp.com -> WhatsApp, without misrouting gemini.google.com to Google Calendar).
	function specialForBody(body: string): var {
		var first = (body || "").trim().split("\n")[0].trim().toLowerCase();
		if (!/^[a-z0-9.-]+\.[a-z]{2,}$/.test(first))
			return null;
		return Prefs.specials.find(sp => {
			var host = root.specialHost(sp);
			return host !== "" && (first === host || first.endsWith("." + host));
		}) ?? null;
	}

	function displayAppName(n): string {
		var web = specialForBody(n.body);
		if (web)
			return web.app;
		var raw = (n.appName || n.desktopEntry || "").trim();
		if (raw === "")
			return "";
		var entry = (n.desktopEntry ? DesktopEntries.byId(n.desktopEntry) : null)
			?? DesktopEntries.byId(raw)
			?? (raw.includes(".") ? DesktopEntries.heuristicLookup(raw) : null);
		return entry?.name || raw;
	}

	// Browser notifications put the origin domain on line 1; drop it once it became the app name.
	function displayBody(body: string): string {
		if (!specialForBody(body))
			return body || "";
		var trimmed = (body || "").trim();
		var nl = trimmed.indexOf("\n");
		return nl < 0 ? "" : trimmed.slice(nl + 1).trim();
	}

	function row(n, when: double): var {
		var now = Date.now();
		return root.withoutAppTitle({
			nid: n.id,
			appName: root.displayAppName(n),
			rawApp: n.appName || n.desktopEntry || "",
			desktopEntry: n.desktopEntry || "",
			summary: n.summary || "",
			body: root.displayBody(n.body),
			urgency: n.urgency,
			image: n.image || "",
			appIcon: n.appIcon || "",
			actions: root.buttonActions(n.actions),
			time: when || now,
			// For a toast: when its timeout started (see the expiry timer).
			shownAt: now,
			timeout: root.toastTimeoutFor(n),
			// For a toast: under the pointer, which keeps it (see holdToast()).
			held: false,
			// Precomputed group metadata for history rows (updated by syncGroups()).
			groupHead: false,
			groupCount: 0
		});
	}

	// A title that only repeats the app's name (Ghostty's): the body's first line takes its place.
	function withoutAppTitle(r): var {
		if (r.appName === "" || r.summary.trim().toLowerCase() !== r.appName.toLowerCase() || r.body.trim() === "")
			return r;
		var lines = r.body.trim().split("\n");
		r.summary = lines[0].trim();
		r.body = lines.slice(1).join("\n").trim();
		return r;
	}

	// A toast under the pointer stays; when the pointer leaves, its timeout
	// starts over.
	function holdToast(nid, held): void {
		var i = root.indexIn(root.toasts, nid);
		if (i < 0)
			return;
		root.toasts.setProperty(i, "held", held);
		if (!held)
			root.toasts.setProperty(i, "shownAt", Date.now());
	}

	// The actions worth a button: "default" is a click on the card itself.
	function buttonActions(actions): var {
		var out = [];
		for (var i = 0; i < actions.length; i++) {
			var ident = (actions[i].identifier || "").trim();
			var label = (actions[i].text || "").trim();
			if (ident === "" || ident === "default" || ident === "settings")
				continue;
			if (label === "" || label.toLowerCase() === "action" || label.toLowerCase() === "activate")
				continue;
			out.push({ identifier: actions[i].identifier, text: label });
		}
		return out;
	}

	function toastTimeoutFor(n): int {
		if (n.urgency === NotificationUrgency.Critical || n.expireTimeout === 0)
			return 0;
		if (n.expireTimeout > 0)
			return n.expireTimeout < 100 ? Math.round(n.expireTimeout * 1000) : n.expireTimeout;
		return root.toastTimeoutMs;
	}

	function indexIn(model, nid): int {
		for (var i = 0; i < model.count; i++) {
			if (model.get(i).nid === nid)
				return i;
		}
		return -1;
	}

	function removeFrom(model, nid): void {
		var i = root.indexIn(model, nid);
		if (i >= 0)
			model.remove(i);
	}

	// The notification itself, while its app still has it open.
	function live(nid): var {
		return server.trackedNotifications.values.find(n => n.id === nid) ?? null;
	}

	// An image sent with a notification lives only as long as it does: a lock keeps it
	// while the center shows the row.
	function keepImage(n): void {
		if (root.imageLocks[n.id] || !n.image.startsWith("image://qsimage/"))
			return;
		root.imageLocks[n.id] = imageLock.createObject(root, { object: n });
	}

	function releaseImage(nid): void {
		root.imageLocks[nid]?.destroy();
		delete root.imageLocks[nid];
	}

	function playSound(): void {
		var now = Date.now();
		if (now - root.lastSoundAt < 250)
			return;
		root.lastSoundAt = now;
		Quickshell.execDetached(["pw-play", "/usr/share/sounds/freedesktop/stereo/message.oga"]);
	}

	// The toasts from `from` on sink away under the newer ones.
	function overflowToasts(from: int): void {
		for (var j = root.toasts.count - 1; j >= from; j--) {
			root.toastOverflowed(root.toasts.get(j).nid);
			root.toasts.remove(j);
		}
	}

	function unhold(nid): void {
		if (root.heldDuringQuiet.includes(nid))
			root.heldDuringQuiet = root.heldDuringQuiet.filter(id => id !== nid);
	}

	function flushHeld(): void {
		var ids = root.heldDuringQuiet;
		root.heldDuringQuiet = [];
		var alive = ids.filter(id => root.indexIn(root.history, id) >= 0);
		var show = alive.slice(-root.maxToasts);
		if (show.length === 0)
			return;
		var now = Date.now();
		var play = false;
		for (const id of show) {
			var n = root.live(id);
			if (n) {
				root.toasts.insert(0, root.row(n));
				if (!n.hints["suppress-sound"])
					play = true;
			} else {
				var hi = root.indexIn(root.history, id);
				if (hi < 0)
					continue;
				var h = root.history.get(hi);
				root.toasts.insert(0, {
					nid: h.nid, appName: h.appName, rawApp: h.rawApp, desktopEntry: h.desktopEntry,
					summary: h.summary, body: h.body, urgency: h.urgency, image: h.image, appIcon: h.appIcon,
					actions: [], time: h.time, shownAt: now, timeout: root.toastTimeoutMs,
					held: false, groupHead: false, groupCount: 0
				});
				play = true;
			}
		}
		root.overflowToasts(root.maxToasts);
		if (play)
			root.playSound();
	}

	function showToast(n): void {
		if (Modes.quiet && n.urgency !== NotificationUrgency.Critical) {
			if (!root.heldDuringQuiet.includes(n.id))
				root.heldDuringQuiet = root.heldDuringQuiet.concat([n.id]);
			return;
		}
		var i = root.indexIn(root.toasts, n.id);
		if (i >= 0) {
			var updated = root.row(n);
			// The pointer is still over it: no enter or leave comes to say so.
			updated.held = root.toasts.get(i).held;
			root.toasts.set(i, updated);
			root.toasts.move(i, 0, 1);
		} else {
			root.toasts.insert(0, root.row(n));
			root.overflowToasts(root.maxToasts);
		}
		// The sender plays its own (an alarm).
		if (!n.hints["suppress-sound"])
			root.playSound();
	}

	// A replaced notification (replaces_id) keeps its object and changes its
	// properties, several at once: collect them into one update.
	function queueUpdate(nid): void {
		root.pendingUpdates[nid] = true;
		Qt.callLater(root.flushUpdates);
	}

	function flushUpdates(): void {
		var pending = root.pendingUpdates;
		root.pendingUpdates = {};
		for (var key in pending) {
			var n = root.live(Number(key));
			if (!n)
				continue;
			root.keepImage(n);
			// New content: back to the top, as its toast.
			var i = root.indexIn(root.history, n.id);
			if (i >= 0) {
				root.history.set(i, root.row(n));
				root.history.move(i, 0, 1);
			} else {
				root.history.insert(0, root.row(n));
			}
			root.regroup();
			root.syncGroups();
			historySave.restart();
			root.showToast(n);
		}
	}

	// Recomputes pre-baked groupHead and groupCount roles on history rows in one O(N) pass.
	function syncGroups(): void {
		var counts = {};
		for (var i = 0; i < root.history.count; i++) {
			var a = root.history.get(i).appName;
			counts[a] = (counts[a] ?? 0) + 1;
		}
		var prev = "";
		for (var j = 0; j < root.history.count; j++) {
			var r = root.history.get(j);
			var head = j === 0 || r.appName !== prev;
			var cnt = counts[r.appName] ?? 0;
			if (r.groupHead !== head)
				root.history.setProperty(j, "groupHead", head);
			if (r.groupCount !== cnt)
				root.history.setProperty(j, "groupCount", cnt);
			prev = r.appName;
		}
	}

	// The center keeps an app's notifications together, under the newest: the row at 0's
	// app gathers its others right after it.
	function regroup(): void {
		if (root.history.count < 2)
			return;
		var app = root.history.get(0).appName;
		var to = 1;
		for (var i = 1; i < root.history.count; i++) {
			if (root.history.get(i).appName !== app)
				continue;
			if (i !== to)
				root.history.move(i, to, 1);
			to++;
		}
	}

	// An app's icon by its special, desktop entry or name, else the icon it named; "" for none.
	function appIconFor(desktopEntry: string, appName: string, appIcon: string): string {
		var sp = appName !== "" ? Prefs.specials.find(s => s.app === appName) : null;
		if (sp?.appIcon) {
			var spPath = Commands.iconSource(sp.appIcon);
			if (spPath !== "")
				return spPath;
		}
		var entry = (desktopEntry !== "" ? DesktopEntries.byId(desktopEntry) : null) ?? (appName !== "" ? DesktopEntries.heuristicLookup(appName) : null);
		var name = entry?.icon || (appIcon !== "" && !appIcon.includes("/") && !appIcon.startsWith("image:") ? appIcon : "");
		return name !== "" ? Quickshell.iconPath(name, true) : "";
	}

	// Every notification of one app, as its group's X in the center.
	function dismissApp(appName: string): void {
		for (var i = root.history.count - 1; i >= 0; i--) {
			if (root.history.get(i).appName === appName)
				root.dismiss(root.history.get(i).nid);
		}
	}

	function dismiss(nid): void {
		root.live(nid)?.dismiss();
		root.unhold(nid);
		root.removeFrom(root.toasts, nid);
		root.removeFrom(root.history, nid);
		root.syncGroups();
		root.releaseImage(nid);
		historySave.restart();
	}

	function invoke(nid, identifier: string): void {
		var n = root.live(nid);
		var action = n?.actions.find(a => a.identifier === identifier);
		if (!action)
			return;
		action.invoke();
		if (n.resident)
			root.removeFrom(root.toasts, nid);
		else
			root.dismiss(nid);
	}

	// A click on the card: its default action, or else its app's window.
	function activate(nid): void {
		var i = root.indexIn(root.history, nid);
		var entry = i >= 0 ? root.history.get(i) : null;
		var isDefault = a => a.identifier === "default";
		var sp = entry ? Prefs.specials.find(s => s.app === entry.appName) : null;
		var key = entry ? (entry.desktopEntry || entry.rawApp || entry.appName) : "";
		var titleHint = entry ? entry.summary : "";
		// For a special web-app that closes its prior notification on each message (WhatsApp),
		// its newest open one leads to the same window. Never borrow another tab's action for a
		// multi-tab browser, which would focus the wrong tab.
		var n = root.live(nid) ?? (sp && entry ? server.trackedNotifications.values.filter(t =>
			root.displayAppName(t) === entry.appName && t.actions.some(isDefault)).pop() : null);
		var action = n?.actions.find(isDefault);
		var critical = root.live(nid)?.urgency === NotificationUrgency.Critical;
		// Close any exclusive-keyboard drawer first so Hyprland accepts the app's activation.
		var hadPanel = Panels.active !== "";
		if (hadPanel)
			Panels.close();
		var run = () => {
			if (action)
				action.invoke();
			// After the browser's own activation: arriving together, they left the special closed.
			if (sp) {
				specialAfterAction.name = sp.name;
				specialAfterAction.restart();
			} else if (!action && key !== "")
				Hypr.focusApp(key, titleHint);
			// A critical one (the timer's alarm) is seen once clicked: it closes.
			if (critical)
				root.dismiss(nid);
		};
		root.removeFrom(root.toasts, nid);
		if (hadPanel) {
			pendingActivation = run;
			activateAfterClose.restart();
		} else {
			run();
		}
	}

	property var pendingActivation: null
	Timer {
		id: activateAfterClose
		interval: 40
		onTriggered: {
			var fn = root.pendingActivation;
			root.pendingActivation = null;
			if (fn)
				fn();
		}
	}

	Timer {
		id: specialAfterAction
		property string name
		interval: 300
		onTriggered: Hypr.showSpecial(name)
	}

	function clear(): void {
		for (var n of server.trackedNotifications.values.slice())
			n.dismiss();
		root.heldDuringQuiet = [];
		root.toasts.clear();
		root.history.clear();
		for (var nid in root.imageLocks)
			root.releaseImage(nid);
		historySave.restart();
	}

	// The newest toast, or once it has gone the newest in the center.
	function latestNid(): var {
		var latest = root.toasts.count > 0 ? root.toasts : root.history;
		return latest.count > 0 ? latest.get(0).nid : null;
	}

	function dismissLatest(): void {
		var nid = root.latestNid();
		if (nid !== null)
			root.dismiss(nid);
	}

	// As a click on it: to the conversation, to answer.
	function activateLatest(): void {
		var nid = root.latestNid();
		if (nid !== null)
			root.activate(nid);
	}

	// Opening any panel dismisses transient toasts; closing a panel after Focus ended flushes held ones.
	Connections {
		target: Panels
		function onActiveChanged() {
			if (Panels.active === "notifications")
				root.heldDuringQuiet = [];
			if (Panels.active !== "")
				root.toasts.clear();
			else if (!Modes.quiet && root.heldDuringQuiet.length > 0)
				root.flushHeld();
		}
	}

	Timer {
		interval: 500
		running: root.toasts.count > 0
		repeat: true
		onTriggered: {
			var now = Date.now();
			for (var i = root.toasts.count - 1; i >= 0; i--) {
				var t = root.toasts.get(i);
				if (t.timeout === 0 || t.held)
					continue;
				// Only the toast goes: the notification stays open in the
				// center, where its actions still have to work.
				if (now - t.shownAt >= t.timeout)
					root.toasts.remove(i);
			}
		}
	}

	Component {
		id: imageLock

		RetainableLock {
			locked: true
		}
	}

	NotificationServer {
		id: server
		keepOnReload: true
		bodySupported: true
		bodyMarkupSupported: false
		actionsSupported: true
		imageSupported: true
		persistenceSupported: false

		onNotification: n => {
			var appName = (n.appName || n.desktopEntry || "").trim();
			if (n.summary.trim() === "" && n.body.trim() === "" && appName === "" && !n.image)
				return;
			n.tracked = true;
			var id = n.id;
			root.keepImage(n);
			root.restoreHistory();
			var at = n.lastGeneration && root.restoredIds[id] ? root.indexIn(root.history, root.restoredIds[id]) : -1;
			if (at >= 0) {
				root.history.set(at, root.row(n, root.history.get(at).time));
				delete root.restoredIds[id];
			} else {
				root.removeFrom(root.history, id);
				root.history.insert(0, root.row(n));
				root.regroup();
			}
			historySave.restart();
			while (root.history.count > root.historyLimit) {
				var old = root.history.get(root.historyLimit).nid;
				root.live(old)?.dismiss();
				root.history.remove(root.historyLimit);
				root.releaseImage(old);
			}
			root.syncGroups();
			// Kept over a reload: already seen, so no toast this time.
			if (!n.lastGeneration)
				root.showToast(n);
			var changed = () => root.queueUpdate(id);
			n.summaryChanged.connect(changed);
			n.bodyChanged.connect(changed);
			n.appNameChanged.connect(changed);
			n.appIconChanged.connect(changed);
			n.imageChanged.connect(changed);
			n.urgencyChanged.connect(changed);
			n.actionsChanged.connect(changed);
			n.closed.connect(() => {
				root.unhold(id);
				root.removeFrom(root.toasts, id);
			});
		}
	}

	// What the keys press (binds.lua): no process for a press.
	GlobalShortcut {
		appid: "shell"
		name: "notification-open"
		onPressed: root.activateLatest()
	}

	GlobalShortcut {
		appid: "shell"
		name: "notification-close"
		onPressed: root.dismissLatest()
	}
}
