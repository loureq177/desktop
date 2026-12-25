.pragma library

// Pure domain model for Settings, Hyprland Lua/idle/XKB codecs, and display arrangement geometry.

// --- Lua & config codecs -----------------------------------------------------

function quote(text) {
	return '"' + String(text).replace(/\\/g, "\\\\").replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"';
}

function unquote(lit) {
	return lit.slice(1, -1).replace(/\\(["\\nt])/g, (_, c) => c === "n" ? "\n" : c === "t" ? "\t" : c);
}

function literal(v) {
	return typeof v === "boolean" || typeof v === "number" ? String(v) : quote(v);
}

// Formats a `return { ... }` Lua table. With `raw`, values are already Lua expressions;
// otherwise values are plain objects formatted as `{ k = v, ... }` (skipping undefined/null).
function formatTable(header, map, raw) {
	var formatKey = f => /^[A-Za-z_]\w*$/.test(f) ? f : "[" + quote(f) + "]";
	var lines = Object.keys(map).sort().map(k => {
		var v = map[k];
		var body = raw ? String(v) : "{ " + Object.keys(v).filter(f => v[f] !== undefined && v[f] !== null)
			.map(f => formatKey(f) + " = " + literal(v[f])).join(", ") + " }";
		return "\t[" + quote(k) + "] = " + body + ",";
	});
	return header + "return {\n" + lines.join("\n") + (lines.length > 0 ? "\n" : "") + "}\n";
}

// Parses a `return { ["k"] = ... }` Lua table. With `raw`, keeps values as raw Lua strings;
// otherwise parses `{ field = "str"|num|bool, ... }` (including `["quoted"] = ...`) into JS objects.
function parseTable(text, raw) {
	var found = {};
	for (const line of String(text || "").split("\n")) {
		var m = /^\s*\[("(?:[^"\\]|\\.)*")\]\s*=\s*(.+?)\s*,?\s*$/.exec(line);
		if (!m)
			continue;
		var key = unquote(m[1]);
		if (raw) {
			found[key] = m[2];
			continue;
		}
		var body = /^\{(.*)\}$/.exec(m[2]);
		if (!body)
			continue;
		var entry = {};
		var re = /(?:\[("(?:[^"\\]|\\.)*")\]|(\w+))\s*=\s*("(?:[^"\\]|\\.)*"|true|false|-?\d+(?:\.\d+)?)/g, f;
		while ((f = re.exec(body[1])) !== null) {
			var k = f[1] ? unquote(f[1]) : f[2];
			var v = f[3];
			entry[k] = v.startsWith('"') ? unquote(v) : v === "true" ? true : v === "false" ? false : Number(v);
		}
		found[key] = entry;
	}
	return found;
}

function luaTree(name, value) {
	return name.split(/[:.]/).reverse().reduce((inner, part) => "{ [" + quote(part) + "] = " + inner + " }", value);
}

function monitorCall(m, savedDisplays, change) {
	var out = displayOutput(m);
	if (change && change.disabled === true)
		return "hl.monitor({ output = " + quote(out) + ", disabled = true })";
	var saved = savedDisplays && savedDisplays[out];
	var f = Object.assign({ mode: currentMode(m), position: m.x + "x" + m.y, scale: snapScale(m.scale), transform: m.transform },
		saved && saved.vrr !== undefined ? { vrr: saved.vrr } : {}, change);
	return "hl.monitor({ output = " + quote(out) + ", disabled = false, mode = " + quote(f.mode) + ", position = " + quote(f.position)
		+ ", scale = " + f.scale + ", transform = " + f.transform + (f.vrr !== undefined ? ", vrr = " + f.vrr : "") + " })";
}

function parseIdle(text) {
	var found = {};
	for (const line of String(text || "").split("\n")) {
		var m = /^\$(\w+)\s*=\s*(\d+)\s*$/.exec(line);
		if (m)
			found[m[1]] = Number(m[2]);
	}
	return found;
}

function formatIdle(map) {
	return "# Written by the shell's settings: hypridle's times in seconds, over\n"
		+ "# hypridle.conf's. A line taken out goes back to it.\n"
		+ Object.keys(map).sort().map(k => "$" + k + " = " + map[k] + "\n").join("");
}

function parseXkbLayouts(text) {
	var raw = String(text || "");
	var start = raw.indexOf("! layout");
	if (start < 0)
		return [];
	var end = raw.indexOf("!", start + 1);
	var block = end < 0 ? raw.slice(start) : raw.slice(start, end);
	return block.split("\n").slice(1).map(l => /^\s+(\S+)\s+(.+)$/.exec(l)).filter(m => m)
		.map(m => ({ label: m[2].trim(), value: m[1] })).sort((a, b) => a.label.localeCompare(b.label));
}

// --- Display helpers ---------------------------------------------------------

function isActiveMonitor(m) {
	return !!m && !m.disabled && m.x > -10000;
}

function snapScale(v) {
	var n = Number(v);
	if (!n || n <= 0)
		return 1;
	var k = Math.round(n * 120);
	return k > 0 && Math.abs(n - k / 120) < 0.005 ? k / 120 : n;
}

function logicalSize(m, change) {
	var rawW = m.width, rawH = m.height;
	if (change && typeof change.mode === "string") {
		var match = /^(\d+)x(\d+)/.exec(change.mode);
		if (match) {
			rawW = Number(match[1]);
			rawH = Number(match[2]);
		}
	}
	var scale = snapScale(change && change.scale !== undefined ? change.scale : m.scale);
	var transform = change && change.transform !== undefined ? change.transform : (m.transform ?? 0);
	var turned = transform % 2 === 1;
	return {
		w: Math.round((turned ? rawH : rawW) / scale),
		h: Math.round((turned ? rawW : rawH) / scale)
	};
}

function displayOutput(m) {
	return m.description ? "desc:" + m.description : m.name;
}

function layoutKey(outputs) {
	return "layout:" + outputs.slice().sort().join("|");
}

function isLayoutKey(key) {
	return String(key || "").startsWith("layout:");
}

// Clean wp_fractional_scale_v1 (N/120) scale factors across 50%..300%: 5% steps through 200%,
// 10%/25% steps above 200%, plus standard thirds/sixths (67%, 83%, 133%, 167%, 233%, 267%).
// Every value is an exact N/120 multiple so clients and Hyprland stay on the same fractional grid
// (paired with debug.disable_scale_checks in hyprland.lua so Hyprland accepts non-divisor steps).
var SCALE_NUMERATORS = (function() {
	var ks = [80, 100, 160, 200, 270, 280, 320, 330];
	for (var k = 60; k <= 240; k += 6)
		ks.push(k);
	for (var k2 = 252; k2 <= 360; k2 += 12)
		ks.push(k2);
	return ks.sort((a, b) => a - b);
})();

function scales() {
	return SCALE_NUMERATORS.map(k => k / 120);
}

function currentMode(m) {
	return m.width + "x" + m.height + "@" + m.refreshRate.toFixed(2);
}

function builtIn(m) {
	return /^(eDP|LVDS|DSI)/.test(m.name);
}

function displayName(m) {
	if (builtIn(m))
		return "Built-in display";
	var named = [m.make, m.model].filter(t => t && t !== "Unknown").join(" ").trim();
	return named || m.description || m.name;
}

// --- Entry formatting, parsing, stepping & colors ----------------------------

function hyprColorInput(reported) {
	var m = /^([0-9a-f]{2})([0-9a-f]{6})\b/i.exec(String(reported).trim());
	return m ? "rgba(" + m[2] + m[1] + ")" : String(reported);
}

function display(e) {
	if (e.valueText !== undefined)
		return e.valueText;
	if (e.kind === "bool")
		return e.value ? "On" : "Off";
	if (e.kind === "enum")
		return String((e.choices ?? []).find(c => c.value === e.value)?.label ?? e.value);
	if (e.unit === "%" && (e.kind === "int" || e.kind === "float"))
		return Math.round(Number(e.value) * (e.max !== null && e.max <= 1 ? 100 : 1)) + "%";
	if (e.unit && (e.kind === "int" || e.kind === "float"))
		return Number(Number(e.value).toFixed(3)) + (/^[a-z]/.test(e.unit) ? " " : "") + e.unit;
	if (e.kind === "float")
		return String(Number(Number(e.value).toFixed(3)));
	if (e.kind === "color" && e.source === "hyprland")
		return hyprColorInput(e.value);
	return ["", "[[EMPTY]]"].includes(String(e.value)) ? (e.emptyLabel ?? "None") : String(e.value);
}

function inputText(e) {
	return e.kind === "color" && e.source === "hyprland" ? hyprColorInput(e.value) : String(e.value);
}

function range(e) {
	return e && e.min !== null && e.min !== undefined && e.max !== null && e.max !== undefined ? " (" + e.min + "–" + e.max + ")" : "";
}

function describe(e) {
	var more = e.section !== "advanced" ? ""
		: e.source === "hyprland" ? e.name + range(e) + " · default " + display(Object.assign({}, e, { value: e.defaultValue }))
		: e.source === "ui" ? e.name + " in ui.toml" : "";
	return [e.desc || "", more].filter(t => t !== "").join(" · ");
}

function swatch(e) {
	if (e.presets)
		return String(e.value);
	if (e.kind !== "color")
		return "";
	var v = String(e.value).trim();
	var m = /^([0-9a-f]{2})([0-9a-f]{6})\b/i.exec(v);
	if (e.source === "hyprland" && m)
		return "#" + m[1] + m[2];
	var rgba = /^rgba\(([0-9a-f]{6})([0-9a-f]{2})\)$/i.exec(v);
	return rgba ? "#" + rgba[2] + rgba[1] : /^#[0-9a-f]{6}$/i.test(v) ? v : "";
}

function parse(e, text) {
	var t = String(text).trim();
	if (e.kind !== "int" && e.kind !== "float")
		return t;
	var n = Number(t.replace(",", "."));
	if (t === "" || isNaN(n))
		return undefined;
	if ((e.min !== null && e.min !== undefined && n < e.min) || (e.max !== null && e.max !== undefined && n > e.max))
		return undefined;
	return e.kind === "int" ? Math.round(n) : Number(n.toFixed(4));
}

function clamp(e, n) {
	if (e.min !== null && e.min !== undefined)
		n = Math.max(e.min, n);
	if (e.max !== null && e.max !== undefined)
		n = Math.min(e.max, n);
	return e.kind === "float" ? Number(n.toFixed(4)) : n;
}

function stepped(e, delta) {
	if (e.kind === "bool")
		return delta > 0;
	if (e.kind === "enum") {
		if (!e.choices || e.choices.length === 0)
			return undefined;
		var i = e.choices.findIndex(c => c.value === e.value);
		return e.choices[Math.max(0, Math.min(e.choices.length - 1, i + delta))].value;
	}
	if (e.kind === "int" || e.kind === "float")
		return clamp(e, Number(e.value) + delta * e.step);
	return undefined;
}

// --- 2D monitor arrangement geometry -----------------------------------------

function overlaps(a, b) {
	return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
}

function touching(a, b) {
	var side = (a.x + a.w === b.x || b.x + b.w === a.x) && a.y < b.y + b.h && b.y < a.y + a.h;
	var stacked = (a.y + a.h === b.y || b.y + b.h === a.y) && a.x < b.x + b.w && b.x < a.x + a.w;
	return side || stacked;
}

function apart(draft) {
	if (draft.length < 2)
		return false;
	var seen = { 0: true };
	var queue = [0];
	var count = 1;
	while (queue.length > 0) {
		var cur = queue.shift();
		for (var j = 0; j < draft.length; j++) {
			if (!seen[j] && touching(draft[cur], draft[j])) {
				seen[j] = true;
				count++;
				queue.push(j);
			}
		}
	}
	return count < draft.length;
}

function layoutValid(draft) {
	for (var i = 0; i < draft.length; i++)
		for (var j = i + 1; j < draft.length; j++)
			if (overlaps(draft[i], draft[j]))
				return false;
	return !apart(draft);
}

function canPlace(draft, i, x, y) {
	var moved = Object.assign({}, draft[i], { x: x, y: y });
	if (draft.some((o, j) => j !== i && overlaps(moved, o)))
		return false;
	var next = draft.slice();
	next[i] = moved;
	return !apart(next);
}

function moveStop(draft, selected, dx, dy) {
	var s = draft[selected];
	if (!s || draft.length < 2)
		return null;
	var horizontal = dx !== 0;
	var dir = horizontal ? dx : dy;
	var at = horizontal ? s.x : s.y;
	var size = horizontal ? s.w : s.h;
	var stops = [];
	for (const o of draft) {
		if (o === s)
			continue;
		var start = horizontal ? o.x : o.y, length = horizontal ? o.w : o.h;
		stops.push(start - size, start, start + length - size, start + length);
	}
	stops = stops.filter(v => dir > 0 ? v > at : v < at).sort((a, b) => dir > 0 ? a - b : b - a);
	for (const v of stops) {
		var nx = horizontal ? v : s.x, ny = horizontal ? s.y : v;
		if (canPlace(draft, selected, nx, ny))
			return { x: nx, y: ny };
	}
	// Cross-axis fallback: slide flush onto the nearest neighbor edge in `dir` without leaving a gap.
	var best = null, bestPrimary = Infinity, bestSecondary = Infinity;
	for (const o of draft) {
		if (o === s)
			continue;
		var target = horizontal ? (dir > 0 ? o.x + o.w : o.x - s.w) : (dir > 0 ? o.y + o.h : o.y - s.h);
		if (dir > 0 ? target <= at : target >= at)
			continue;
		var pDist = Math.abs(target - at);
		var oStart = horizontal ? o.y : o.x, oLen = horizontal ? o.h : o.w;
		var sStart = horizontal ? s.y : s.x, sLen = horizontal ? s.h : s.w;
		var candidates = [oStart, oStart + oLen - sLen, Math.round(oStart + (oLen - sLen) / 2)];
		for (const sec of candidates) {
			var cx = horizontal ? target : sec;
			var cy = horizontal ? sec : target;
			if (!canPlace(draft, selected, cx, cy))
				continue;
			var sDist = Math.abs(sec - sStart);
			if (pDist < bestPrimary || (pDist === bestPrimary && sDist < bestSecondary)) {
				best = { x: cx, y: cy };
				bestPrimary = pDist;
				bestSecondary = sDist;
			}
		}
	}
	return best;
}

function _projectToCluster(cluster, size, x, y, reach) {
	var snapCoord = (val, minV, maxV, anchors) => {
		var c = Math.max(minV, Math.min(maxV, val));
		var chosen = c, best = reach;
		for (const a of anchors) {
			if (a >= minV && a <= maxV && Math.abs(a - c) < best) {
				best = Math.abs(a - c);
				chosen = a;
			}
		}
		return Math.round(chosen);
	};
	var bestPos = null, bestD2 = Infinity;
	for (const o of cluster) {
		var yAnchors = [o.y, o.y + o.h - size.h, Math.round(o.y + (o.h - size.h) / 2)];
		var xAnchors = [o.x, o.x + o.w - size.w, Math.round(o.x + (o.w - size.w) / 2)];
		var cy = snapCoord(Math.round(y), o.y - size.h + 1, o.y + o.h - 1, yAnchors);
		var cx = snapCoord(Math.round(x), o.x - size.w + 1, o.x + o.w - 1, xAnchors);
		for (const p of [
			{ x: o.x - size.w, y: cy },
			{ x: o.x + o.w, y: cy },
			{ x: cx, y: o.y - size.h },
			{ x: cx, y: o.y + o.h },
		]) {
			var probe = { x: p.x, y: p.y, w: size.w, h: size.h };
			if (cluster.some(c => overlaps(probe, c)))
				continue;
			var d2 = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y);
			if (d2 < bestD2) {
				bestD2 = d2;
				bestPos = p;
			}
		}
	}
	return bestPos;
}

function snapped(draft, i, x, y, reach) {
	var s = draft[i];
	if (!s || draft.length < 2)
		return { x: Math.round(x), y: Math.round(y) };
	var bestX = null, bestY = null;
	for (const o of draft) {
		if (o === s)
			continue;
		var xStops = [o.x - s.w, o.x, Math.round(o.x + (o.w - s.w) / 2), o.x + o.w - s.w, o.x + o.w];
		for (const v of xStops)
			if (Math.abs(v - x) < reach && (bestX === null || Math.abs(v - x) < Math.abs(bestX - x)))
				bestX = v;
		var yStops = [o.y - s.h, o.y, Math.round(o.y + (o.h - s.h) / 2), o.y + o.h - s.h, o.y + o.h];
		for (const v of yStops)
			if (Math.abs(v - y) < reach && (bestY === null || Math.abs(v - y) < Math.abs(bestY - y)))
				bestY = v;
	}
	var rx = Math.round(bestX ?? x), ry = Math.round(bestY ?? y);
	if (canPlace(draft, i, rx, ry))
		return { x: rx, y: ry };
	var others = draft.filter((_, j) => j !== i);
	var validPos = null, validD2 = Infinity;
	var snapCoord = (val, minV, maxV, anchors) => {
		var c = Math.max(minV, Math.min(maxV, val));
		var chosen = c, best = reach;
		for (const a of anchors) {
			if (a >= minV && a <= maxV && Math.abs(a - c) < best) {
				best = Math.abs(a - c);
				chosen = a;
			}
		}
		return Math.round(chosen);
	};
	for (const o of others) {
		var yAnchors = [o.y, o.y + o.h - s.h, Math.round(o.y + (o.h - s.h) / 2)];
		var xAnchors = [o.x, o.x + o.w - s.w, Math.round(o.x + (o.w - s.w) / 2)];
		var cy = snapCoord(ry, o.y - s.h + 1, o.y + o.h - 1, yAnchors);
		var cx = snapCoord(rx, o.x - s.w + 1, o.x + o.w - 1, xAnchors);
		for (const p of [
			{ x: o.x - s.w, y: cy },
			{ x: o.x + o.w, y: cy },
			{ x: cx, y: o.y - s.h },
			{ x: cx, y: o.y + o.h },
		]) {
			if (!canPlace(draft, i, p.x, p.y))
				continue;
			var d2 = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y);
			if (d2 < validD2) {
				validD2 = d2;
				validPos = p;
			}
		}
	}
	return validPos ?? { x: s.x, y: s.y };
}

function _rectDistance(a, b) {
	var dx = Math.max(0, b.x - (a.x + a.w), a.x - (b.x + b.w));
	var dy = Math.max(0, b.y - (a.y + a.h), a.y - (b.y + b.h));
	return dx * dx + dy * dy;
}

function _relativeSide(parent, child) {
	if (child.x === parent.x + parent.w && child.y < parent.y + parent.h && parent.y < child.y + child.h)
		return "right";
	if (child.x + child.w === parent.x && child.y < parent.y + parent.h && parent.y < child.y + child.h)
		return "left";
	if (child.y === parent.y + parent.h && child.x < parent.x + parent.w && parent.x < child.x + child.w)
		return "below";
	if (child.y + child.h === parent.y && child.x < parent.x + parent.w && parent.x < child.x + child.w)
		return "above";
	var dx = (child.x + child.w / 2) - (parent.x + parent.w / 2);
	var dy = (child.y + child.h / 2) - (parent.y + parent.h / 2);
	var nx = Math.abs(dx) / Math.max(1, (parent.w + child.w) / 2);
	var ny = Math.abs(dy) / Math.max(1, (parent.h + child.h) / 2);
	return nx >= ny ? (dx >= 0 ? "right" : "left") : (dy >= 0 ? "below" : "above");
}

function _alignCross(oldParentStart, oldParentLen, newParentStart, newParentLen, oldChildStart, childLen) {
	if (oldChildStart === oldParentStart)
		return newParentStart;
	if (oldChildStart + childLen === oldParentStart + oldParentLen)
		return newParentStart + newParentLen - childLen;
	var oldCenter = oldChildStart + childLen / 2;
	var ratio = oldParentLen > 0 ? (oldCenter - oldParentStart) / oldParentLen : 0.5;
	var target = Math.round(newParentStart + ratio * newParentLen - childLen / 2);
	return Math.max(newParentStart - childLen + 1, Math.min(newParentStart + newParentLen - 1, target));
}

// Re-packs a multi-monitor arrangement after one screen changes logical size (scale/mode/rotation)
// or after an edit disconnects a cluster, preserving relative sides and alignments with zero gaps/overlaps.
function reflowLayout(rects, anchorOutput, newSize) {
	if (!Array.isArray(rects) || rects.length === 0)
		return [];
	var anchorIdx = rects.findIndex(r => r.output === anchorOutput);
	if (anchorIdx < 0)
		anchorIdx = 0;
	var placed = {};
	var anchor = rects[anchorIdx];
	placed[anchorIdx] = Object.assign({}, anchor, {
		w: newSize ? newSize.w : anchor.w,
		h: newSize ? newSize.h : anchor.h
	});
	var placedList = [placed[anchorIdx]];
	var remaining = [];
	for (var i = 0; i < rects.length; i++)
		if (i !== anchorIdx)
			remaining.push(i);
	while (remaining.length > 0) {
		var bestPick = -1, bestParent = -1, bestTouching = false, bestDist = Infinity;
		for (var r = 0; r < remaining.length; r++) {
			var idx = remaining[r];
			for (const pKey of Object.keys(placed)) {
				var pIdx = Number(pKey);
				var touch = touching(rects[pIdx], rects[idx]);
				var dist = touch ? 0 : _rectDistance(rects[pIdx], rects[idx]);
				if (bestPick < 0 || (touch && !bestTouching) || (touch === bestTouching && dist < bestDist)) {
					bestPick = r;
					bestParent = pIdx;
					bestTouching = touch;
					bestDist = dist;
				}
			}
		}
		var childIdx = remaining.splice(bestPick, 1)[0];
		var oldP = rects[bestParent], newP = placed[bestParent], oldC = rects[childIdx];
		var side = _relativeSide(oldP, oldC);
		var ix, iy;
		if (side === "right") {
			ix = newP.x + newP.w;
			iy = _alignCross(oldP.y, oldP.h, newP.y, newP.h, oldC.y, oldC.h);
		} else if (side === "left") {
			ix = newP.x - oldC.w;
			iy = _alignCross(oldP.y, oldP.h, newP.y, newP.h, oldC.y, oldC.h);
		} else if (side === "below") {
			ix = _alignCross(oldP.x, oldP.w, newP.x, newP.w, oldC.x, oldC.w);
			iy = newP.y + newP.h;
		} else {
			ix = _alignCross(oldP.x, oldP.w, newP.x, newP.w, oldC.x, oldC.w);
			iy = newP.y - oldC.h;
		}
		var probe = Object.assign({}, oldC, { x: ix, y: iy });
		if (placedList.some(c => overlaps(probe, c)) || !placedList.some(c => touching(probe, c))) {
			var fallback = _projectToCluster(placedList, oldC, ix, iy, 16);
			if (fallback)
				probe = Object.assign({}, oldC, fallback);
		}
		placed[childIdx] = probe;
		placedList.push(probe);
	}
	var out = rects.map((_, idx) => placed[idx]);
	var x0 = Math.min(...out.map(d => d.x)), y0 = Math.min(...out.map(d => d.y));
	return out.map(d => Object.assign({}, d, { x: d.x - x0, y: d.y - y0 }));
}

// Places monitor `i` at `(x, y)` with magnetic snapping; if moving a bridge monitor in a 3+
// display setup would strand a neighbor, pulls the detached neighbor(s) flush back onto the cluster.
function placeDraft(draft, i, x, y, reach) {
	if (!draft[i] || draft.length < 2)
		return draft.slice();
	var p = snapped(draft, i, x, y, reach);
	if (p.x !== draft[i].x || p.y !== draft[i].y) {
		var direct = draft.slice();
		direct[i] = Object.assign({}, draft[i], p);
		if (layoutValid(direct))
			return direct;
	}
	var others = draft.filter((_, j) => j !== i);
	var target = _projectToCluster(others, draft[i], x, y, reach);
	if (!target)
		return draft.slice();
	var moved = draft.slice();
	moved[i] = Object.assign({}, draft[i], target);
	if (layoutValid(moved))
		return moved;
	return reflowLayout(moved, moved[i].output, null);
}

function normalizePlaces(draft) {
	if (draft.length === 0)
		return {};
	var x0 = Math.min(...draft.map(d => d.x)), y0 = Math.min(...draft.map(d => d.y));
	var places = {};
	for (const d of draft)
		places[d.output] = (d.x - x0) + "x" + (d.y - y0);
	return places;
}

// Power profiles eligible for switching right now: Performance is excluded on battery
// (matching laptop EC/Fn+Q behavior) and whenever PPD reports thermal/lap degradation.
function powerProfileOrder(hasPerformance, batteryPresent, plugged, degraded) {
	var canPerf = !!hasPerformance && (!batteryPresent || !!plugged) && !degraded;
	return canPerf ? ["power-saver", "balanced", "performance"] : ["power-saver", "balanced"];
}

function nextPowerProfile(current, order) {
	if (!Array.isArray(order) || order.length < 2)
		return current || "";
	var i = order.indexOf(current);
	return order[(i + 1) % order.length];
}

// --- Quick Apps (special workspaces) -----------------------------------------

function quickAppKeys(currentKey, freeKeys) {
	var cur = String(currentKey || "").toUpperCase();
	var keys = Array.isArray(freeKeys) ? freeKeys.slice() : [];
	if (cur && !keys.includes(cur))
		keys.push(cur);
	return keys.sort();
}

function quickAppWithKey(data, name, nextKey) {
	if (!data || !Array.isArray(data.specials))
		return data;
	var norm = String(nextKey || "").toUpperCase();
	var oldKey = "";
	var specials = data.specials.map(s => {
		if (s.name !== name)
			return s;
		oldKey = String(s.key || "").toUpperCase();
		return Object.assign({}, s, { key: norm });
	});
	var free = (data.freeKeys ?? []).filter(k => k !== norm);
	if (oldKey && oldKey !== norm && !free.includes(oldKey))
		free.push(oldKey);
	free.sort();
	return Object.assign({}, data, { specials: specials, freeKeys: free });
}

function quickAppWithout(data, name) {
	if (!data || !Array.isArray(data.specials))
		return data;
	var removed = data.specials.find(s => s.name === name);
	if (!removed)
		return data;
	var free = (data.freeKeys ?? []).slice();
	var oldKey = String(removed.key || "").toUpperCase();
	if (oldKey && !free.includes(oldKey))
		free.push(oldKey);
	free.sort();
	return Object.assign({}, data, {
		specials: data.specials.filter(s => s.name !== name),
		freeKeys: free
	});
}
