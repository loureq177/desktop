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
	var saved = savedDisplays && savedDisplays[out];
	var f = Object.assign({ mode: currentMode(m), position: m.x + "x" + m.y, scale: m.scale, transform: m.transform },
		saved && saved.vrr !== undefined ? { vrr: saved.vrr } : {}, change);
	return "hl.monitor({ output = " + quote(out) + ", mode = " + quote(f.mode) + ", position = " + quote(f.position)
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
	return m.x > -10000;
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

function canSlide(draft, i, x, y) {
	var moved = Object.assign({}, draft[i], { x: x, y: y });
	var touches = false;
	for (var j = 0; j < draft.length; j++) {
		if (j === i)
			continue;
		if (overlaps(moved, draft[j]))
			return false;
		if (touching(moved, draft[j]))
			touches = true;
	}
	return draft.length < 2 || touches;
}

function canPlace(draft, i, x, y) {
	if (!canSlide(draft, i, x, y))
		return false;
	var next = draft.slice();
	next[i] = Object.assign({}, draft[i], { x: x, y: y });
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
	// Prefer a stop that keeps peers connected; fall back to sliding a bridge screen (commitMove re-attaches peers).
	for (const check of [canPlace, canSlide]) {
		for (const v of stops) {
			var nx = horizontal ? v : s.x, ny = horizontal ? s.y : v;
			if (check(draft, selected, nx, ny))
				return { x: nx, y: ny };
		}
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
			for (const sec of [oStart, oStart + oLen - sLen, Math.round(oStart + (oLen - sLen) / 2)]) {
				var cx = horizontal ? target : sec;
				var cy = horizontal ? sec : target;
				if (!check(draft, selected, cx, cy))
					continue;
				var sDist = Math.abs(sec - sStart);
				if (pDist < bestPrimary || (pDist === bestPrimary && sDist < bestSecondary)) {
					best = { x: cx, y: cy };
					bestPrimary = pDist;
					bestSecondary = sDist;
				}
			}
		}
		if (best)
			return best;
	}
	return null;
}

// Always project monitor `i` onto the nearest non-overlapping, flush peer edge with comfortable contact.
// Never requires unrelated peers to remain connected during a drag so bridge monitors can move freely.
function snapped(draft, i, x, y, reach, minFraction) {
	var s = draft[i];
	if (!s || draft.length < 2)
		return { x: Math.round(x), y: Math.round(y) };
	var rx = Math.round(x), ry = Math.round(y);
	var snapAxis = (val, minV, maxV, anchors) => {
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
	for (const o of draft) {
		if (o === s)
			continue;
		var minY = minFraction
			? Math.floor(Math.min(s.h, o.h) * minFraction)
			: Math.min(120, Math.floor(Math.min(s.h, o.h) / 2));
		var minX = minFraction
			? Math.floor(Math.min(s.w, o.w) * minFraction)
			: Math.min(120, Math.floor(Math.min(s.w, o.w) / 2));
		var yAnchors = [o.y, o.y + o.h - s.h, Math.round(o.y + (o.h - s.h) / 2)];
		var xAnchors = [o.x, o.x + o.w - s.w, Math.round(o.x + (o.w - s.w) / 2)];
		// Only offer a seam-center snap when another peer actually shares `o`'s right edge.
		if (draft.some(p => p !== s && p !== o && p.x === o.x + o.w))
			xAnchors.push(Math.round(o.x + o.w - s.w / 2));
		var cy = snapAxis(ry, o.y - s.h + minY, o.y + o.h - minY, yAnchors);
		var cx = snapAxis(rx, o.x - s.w + minX, o.x + o.w - minX, xAnchors);
		for (const p of [
			{ x: o.x - s.w, y: cy },
			{ x: o.x + o.w, y: cy },
			{ x: cx, y: o.y - s.h },
			{ x: cx, y: o.y + o.h },
		]) {
			if (!canSlide(draft, i, p.x, p.y))
				continue;
			var d2 = (p.x - x) * (p.x - x) + (p.y - y) * (p.y - y);
			if (d2 < bestD2) {
				bestD2 = d2;
				bestPos = p;
			}
		}
	}
	return bestPos ?? { x: s.x, y: s.y };
}

function normalizeDraft(draft) {
	if (draft.length === 0)
		return [];
	var x0 = Math.min(...draft.map(d => d.x)), y0 = Math.min(...draft.map(d => d.y));
	return draft.map(d => Object.assign({}, d, { x: d.x - x0, y: d.y - y0 }));
}

// Commit monitor `i` at `(x, y)`, re-attach any peers left detached (e.g. after moving a bridge screen),
// and normalize origin to (0, 0). Always returns a connected, overlap-free layout.
function commitMove(draft, i, x, y) {
	if (!draft || i < 0 || i >= draft.length)
		return draft || [];
	var next = draft.map(d => Object.assign({}, d));
	var p = canSlide(next, i, Math.round(x), Math.round(y))
		? { x: Math.round(x), y: Math.round(y) }
		: snapped(next, i, x, y, 0);
	next[i].x = p.x;
	next[i].y = p.y;
	if (!layoutValid(next)) {
		// Keep the component connected to monitor `i` fixed, then snap detached peers flush onto it.
		var inComp = {};
		inComp[i] = true;
		var queue = [i];
		while (queue.length > 0) {
			var cur = queue.shift();
			for (var j = 0; j < next.length; j++) {
				if (!inComp[j] && !overlaps(next[cur], next[j]) && touching(next[cur], next[j])) {
					inComp[j] = true;
					queue.push(j);
				}
			}
		}
		var placed = Object.keys(inComp).map(k => next[Number(k)]);
		var remaining = next.map((d, idx) => ({ d: d, idx: idx })).filter(e => !inComp[e.idx]);
		while (remaining.length > 0) {
			var bestIdx = 0, bestDist = Infinity;
			for (var r = 0; r < remaining.length; r++) {
				var cand = remaining[r].d;
				var cx = cand.x + cand.w / 2, cy = cand.y + cand.h / 2;
				for (const pl of placed) {
					var dx = cx - (pl.x + pl.w / 2), dy = cy - (pl.y + pl.h / 2);
					var dist = dx * dx + dy * dy;
					if (dist < bestDist) {
						bestDist = dist;
						bestIdx = r;
					}
				}
			}
			var item = remaining.splice(bestIdx, 1)[0];
			placed.push(item.d);
			var attached = snapped(placed, placed.length - 1, item.d.x, item.d.y, 240, 0.5);
			item.d.x = attached.x;
			item.d.y = attached.y;
		}
	}
	return normalizeDraft(next);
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

// Recover Hyprland's exact N/120 Wayland fractional scale from 2-decimal IPC values (e.g. 1.33 -> 160/120).
function snapScale(scale) {
	var s = Number(scale) || 1;
	var snapped = Math.round(s * 120) / 120;
	return snapped > 0 && Math.abs(snapped - s) < 0.005 ? snapped : s;
}

function logicalSize(m, change) {
	var mm = /^(\d+)x(\d+)/.exec(String(change?.mode || ""));
	var pw = mm ? Number(mm[1]) : m.width;
	var ph = mm ? Number(mm[2]) : m.height;
	var scale = snapScale(change?.scale ?? m.scale);
	var turned = ((change?.transform ?? m.transform) % 2) === 1;
	return { w: Math.round((turned ? ph : pw) / scale), h: Math.round((turned ? pw : ph) / scale) };
}

// Keep monitors flush with zero overlaps or gaps after one monitor changes scale, mode, or rotation.
function reflowLayout(monitors, targetOutput, change) {
	var active = (monitors || []).filter(m => isActiveMonitor(m));
	if (active.length < 2)
		return null;
	var rects = active.map(m => {
		var out = displayOutput(m);
		var sz = logicalSize(m, out === targetOutput ? change : null);
		return { output: out, x: m.x, y: m.y, w: sz.w, h: sz.h };
	});
	var ti = rects.findIndex(r => r.output === targetOutput);
	if (ti < 0)
		return null;
	var old = logicalSize(active[ti]);
	var dw = rects[ti].w - old.w, dh = rects[ti].h - old.h;
	if (dw === 0 && dh === 0 && layoutValid(rects))
		return null;
	for (var i = 0; i < rects.length; i++) {
		if (i === ti)
			continue;
		if (rects[i].x >= rects[ti].x + old.w)
			rects[i].x += dw;
		if (rects[i].y >= rects[ti].y + old.h)
			rects[i].y += dh;
	}
	if (!layoutValid(rects)) {
		var reach = Math.max(Math.abs(dw), Math.abs(dh)) + 1;
		var placed = [rects[ti]];
		var rest = rects.filter((_, i) => i !== ti)
			.sort((a, b) => (a.y - b.y) || (a.x - b.x));
		for (const r of rest) {
			placed.push(Object.assign({}, r));
			var p = snapped(placed, placed.length - 1, r.x, r.y, reach);
			placed[placed.length - 1].x = p.x;
			placed[placed.length - 1].y = p.y;
		}
		rects = placed;
	}
	return layoutValid(rects) ? normalizePlaces(rects) : null;
}

function applyPlaces(savedDisplays, places) {
	var next = Object.assign({}, savedDisplays);
	var keys = Object.keys(places).sort();
	var layout = {};
	for (const o of keys) {
		layout[o] = places[o];
		if (next[o] && next[o].position !== undefined) {
			var d = Object.assign({}, next[o]);
			delete d.position;
			if (Object.keys(d).length === 0)
				delete next[o];
			else
				next[o] = d;
		}
	}
	next[layoutKey(keys)] = layout;
	return next;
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
