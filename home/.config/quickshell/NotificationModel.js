.pragma library

// Pure grouping, action-comparison, and focus-neighbor helpers for NotificationCenter.qml.

function copyActions(src) {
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

function actionsEqual(existing, next) {
	var len = existing && existing.count !== undefined ? existing.count : (existing ? (existing.length || 0) : 0);
	if (len !== next.length)
		return false;
	for (var i = 0; i < len; i++) {
		var a = existing.get ? existing.get(i) : existing[i];
		if (a.identifier !== next[i].identifier || a.text !== next[i].text)
			return false;
	}
	return true;
}

function pickNeighborBeforeDismiss(vis, nid, fallback) {
	for (var i = 0; i < vis.length; i++) {
		if (vis[i].nid === nid) {
			if (i + 1 < vis.length)
				return vis[i + 1].nid;
			if (i - 1 >= 0)
				return vis[i - 1].nid;
			return 0;
		}
	}
	return fallback;
}

function pickNeighborBeforeDismissApp(vis, appName) {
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

function groupHistory(history) {
	var order = [];
	var byApp = {};
	var n = history && history.count !== undefined ? history.count : (history ? (history.length || 0) : 0);
	for (var i = 0; i < n; i++) {
		var r = history.get ? history.get(i) : history[i];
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
	return { order: order, byApp: byApp };
}
