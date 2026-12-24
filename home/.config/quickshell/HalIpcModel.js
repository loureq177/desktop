.pragma library

// Pure parsing, lookup, and filtering helpers for HalIpc.qml.

function parseBool(raw) {
	var s = String(raw || "").trim().toLowerCase();
	if (s === "on" || s === "true" || s === "1" || s === "yes")
		return true;
	if (s === "off" || s === "false" || s === "0" || s === "no")
		return false;
	return null;
}

function extractActions(raw) {
	var out = [];
	if (!raw)
		return out;
	var len = typeof raw.count === "number" ? raw.count : (raw.length || 0);
	for (var i = 0; i < len; i++) {
		var a = typeof raw.get === "function" ? raw.get(i) : raw[i];
		out.push({ id: String(a.identifier !== undefined && a.identifier !== null ? a.identifier : ""), text: String(a.text !== undefined && a.text !== null ? a.text : "") });
	}
	return out;
}

function findByIdOrLabel(list, target, getId, getLabel) {
	var needle = String(target || "").trim().toLowerCase();
	if (needle === "")
		return null;
	var idNum = parseInt(needle, 10);
	var items = list || [];
	for (var i = 0; i < items.length; i++) {
		var item = items[i];
		if (!item)
			continue;
		var itemId = getId ? getId(item) : null;
		var idMatch = typeof itemId === "number"
			? (!isNaN(idNum) && itemId === idNum)
			: (itemId !== null && itemId !== undefined && String(itemId).toLowerCase() === needle);
		if (idMatch || String(getLabel(item) || "").toLowerCase().indexOf(needle) >= 0)
			return item;
	}
	return null;
}

function findDesktopEntry(all, query, exact) {
	if (exact)
		return exact;
	var needle = String(query || "").toLowerCase();
	var list = all || [];
	for (var i = 0; i < list.length; i++) {
		var c = list[i];
		if (c && (String(c.id || "").toLowerCase() === needle || String(c.name || "").toLowerCase() === needle))
			return c;
	}
	for (var j = 0; j < list.length; j++) {
		var c2 = list[j];
		if (c2 && (String(c2.id || "").toLowerCase().indexOf(needle) >= 0 || String(c2.name || "").toLowerCase().indexOf(needle) >= 0))
			return c2;
	}
	return null;
}

function parseRelativeNumber(raw, current, min, max, isFloat) {
	var s = String(raw || "").trim();
	var num = isFloat ? parseFloat(s) : parseInt(s, 10);
	if (isNaN(num))
		return null;
	var next = (s.charAt(0) === "+" || s.charAt(0) === "-") ? (current + num) : num;
	if (min !== null && min !== undefined && next < min)
		next = min;
	if (max !== null && max !== undefined && next > max)
		next = max;
	return next;
}

function applyBoolToggle(act, current, toggleFn) {
	if (act === "toggle") {
		toggleFn();
		return true;
	}
	var want = parseBool(act);
	if (want !== null) {
		if (current !== want)
			toggleFn();
		return true;
	}
	return act === "status";
}

function filterKeybinds(entries, filter) {
	var q = String(filter || "").trim().toLowerCase();
	var items = [];
	var list = entries || [];
	for (var i = 0; i < list.length; i++) {
		var e = list[i];
		if (!e)
			continue;
		var hay = (String(e.category || "") + " " + String(e.action || "") + " " + String(e.chord || "")).toLowerCase();
		if (q && hay.indexOf(q) < 0)
			continue;
		items.push({
			category: String(e.category || ""),
			action: String(e.action || ""),
			chord: String(e.chord || "")
		});
	}
	return items;
}

function filterApps(all, hidden, query) {
	var q = String(query || "").trim().toLowerCase();
	var hid = hidden || [];
	var out = [];
	var list = all || [];
	for (var i = 0; i < list.length; i++) {
		var e = list[i];
		if (!e)
			continue;
		var eid = String(e.id || "");
		var ename = String(e.name || "");
		var ecom = String(e.comment || "");
		if (q && (eid + " " + ename + " " + ecom).toLowerCase().indexOf(q) < 0)
			continue;
		out.push({
			id: eid,
			name: ename,
			comment: ecom,
			hidden: hid.indexOf(eid) >= 0
		});
	}
	out.sort((a, b) => a.name.localeCompare(b.name));
	return out;
}
