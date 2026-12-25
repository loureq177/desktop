.pragma library

// What the launcher's search does with the text typed: matching names (the
// apps, the actions and the keys) and plain arithmetic.

// Optimal String Alignment (Damerau-Levenshtein) distance between query `a` and any prefix of `b`.
function _prefixEditDist(a, b, maxDist) {
	var m = a.length, n = b.length;
	if (m === 0)
		return 0;
	if (n === 0 || m - n > maxDist)
		return maxDist + 1;
	var cols = Math.min(n, m + maxDist);
	var prev2 = new Array(cols + 1);
	var prev = new Array(cols + 1);
	var curr = new Array(cols + 1);
	for (var j = 0; j <= cols; j++)
		prev[j] = j;
	for (var i = 1; i <= m; i++) {
		curr[0] = i;
		var rowMin = i;
		var ai = a.charCodeAt(i - 1);
		for (var k = 1; k <= cols; k++) {
			var cost = ai === b.charCodeAt(k - 1) ? 0 : 1;
			var v = Math.min(prev[k] + 1, curr[k - 1] + 1, prev[k - 1] + cost);
			if (i > 1 && k > 1 && ai === b.charCodeAt(k - 2) && a.charCodeAt(i - 2) === b.charCodeAt(k - 1)) {
				var tr = prev2[k - 2] + 1;
				if (tr < v)
					v = tr;
			}
			curr[k] = v;
			if (v < rowMin)
				rowMin = v;
		}
		if (rowMin > maxDist)
			return maxDist + 1;
		var tmp = prev2;
		prev2 = prev;
		prev = curr;
		curr = tmp;
	}
	var best = maxDist + 1;
	var minPrefix = Math.max(1, m - maxDist);
	for (var p = minPrefix; p <= cols; p++) {
		if (prev[p] < best)
			best = prev[p];
	}
	return best;
}

function _commonPrefix(a, b) {
	var n = Math.min(a.length, b.length), i = 0;
	while (i < n && a.charCodeAt(i) === b.charCodeAt(i))
		i++;
	return i;
}

// Fold accents/diacritics (incl. Polish ł/Ł) so queries match across Latin locales.
function _fold(text) {
	return String(text || "").toLowerCase().replace(/ł/g, "l").normalize("NFD").replace(/[\u0300-\u036f]/g, "");
}

// Word-boundary-aware fuzzy subsequence (fzy/VS Code style) for acronyms and compact typos ("gcal", "scrnsht").
function _fuzzySubseq(text, ql) {
	var m = ql.length, n = text.length;
	if (m < 2 || m > n)
		return -1;
	var qi = 0, prev = -1, gaps = 0, boundaryHits = 0;
	for (var i = 0; i < n && qi < m; i++) {
		if (text.charCodeAt(i) === ql.charCodeAt(qi)) {
			if (i === 0 || /[^a-z0-9]/.test(text[i - 1]))
				boundaryHits++;
			if (prev !== -1 && i > prev + 1)
				gaps += i - prev - 1;
			prev = i;
			qi++;
		}
	}
	if (qi < m)
		return -1;
	if (gaps > m && boundaryHits < Math.min(2, m))
		return -1;
	return gaps * 0.05 - boundaryHits * 0.1;
}

function _tokenWordScore(words, t, allowTwoCharSubstr) {
	var best = -1;
	var maxDist = t.length >= 7 ? 2 : t.length >= 4 ? 1 : 0;
	for (var i = 0; i < words.length; i++) {
		var w = words[i];
		var s = -1;
		if (w === t)
			s = 0;
		else if (w.startsWith(t))
			s = 1;
		else if ((allowTwoCharSubstr ? t.length >= 2 : t.length >= 3) && w.includes(t))
			s = 2;
		else if (maxDist > 0) {
			var headOk = w[0] === t[0] || (w.length > 1 && w[0] === t[1] && w[1] === t[0]);
			var cp = _commonPrefix(t, w);
			// Prefix edit-distance against a longer word requires sharing >=2 leading chars (or
			// initial transposition) so "smile" matches "smiling" without matching "silence".
			var prefixOk = w.length <= t.length || cp >= 2 || (w.length > 1 && w[0] === t[1] && w[1] === t[0]);
			if (headOk && prefixOk) {
				var d = _prefixEditDist(t, w, maxDist);
				if (d <= maxDist)
					s = 2 + d + (1 - cp / t.length) * 0.9;
			}
		}
		if (s !== -1 && (best === -1 || s < best)) {
			best = s;
			if (best === 0)
				return 0;
		}
	}
	return best;
}

// How well ql (lowercase) matches text: 0 prefix, 1 word-start, 2 substring, 3+ fuzzy subsequence
// or Damerau-Levenshtein prefix distance (typos & inflections); -1 when it does not match.
function fieldScore(text, ql) {
	var h = _fold(text);
	var q = _fold(ql);
	if (h === "" || q === "")
		return -1;
	var at = h.indexOf(q);
	if (at === 0)
		return 0;
	var words = h.split(/[^a-z0-9]+/).filter(w => w !== "");
	if (at > 0)
		return words.some(w => w.startsWith(q)) ? 1 : q.length > 1 ? 2 : -1;
	if (q.length < 2)
		return -1;
	var ws = _tokenWordScore(words, q, true);
	if (ws !== -1)
		return ws;
	var fz = _fuzzySubseq(h, q);
	return fz !== -1 ? 3 + Math.max(0, fz) : -1;
}

function _matchSingle(fields, ql) {
	for (var i = 0; i < fields.length; i++) {
		if (ql.length === 1 && fields[i][1] > 0)
			continue;
		var s = fieldScore(fields[i][0], ql);
		if (s !== -1)
			return fields[i][1] + s;
	}
	return -1;
}

// How well q matches fields [[text, weight], ...]: the first match's weight plus
// its fieldScore; lower is better, -1 none, 0 when nothing is typed. Multi-word queries
// fall back to matching every word across any field ("record mic", "move ws").
function matchScore(fields, q) {
	var ql = (q || "").toLowerCase().trim();
	if (ql === "")
		return 0;
	var direct = _matchSingle(fields, ql);
	if (direct !== -1 || ql.indexOf(" ") === -1)
		return direct;
	var words = ql.split(/\s+/);
	var total = 1;
	for (var i = 0; i < words.length; i++) {
		var s = _matchSingle(fields, words[i]);
		if (s === -1)
			return -1;
		total += s;
	}
	return total;
}

// Emoji keyword search: exact word (0), prefix (1), substring >=3 chars (2), Damerau-Levenshtein
// prefix distance (3+ with common-prefix tie-break: "smile"->"smiling", "smiel"->"smile", "write"->"writing").
// Folds accents/diacritics and searches every token across the full description.
function emojiScore(keywords, q) {
	var ql = _fold(q).trim();
	if (ql === "")
		return 0;
	var hay = _fold(keywords);
	var words = hay.split(/[^a-z0-9]+/).filter(w => w !== "");
	if (words.length === 0)
		return -1;
	var tokens = ql.split(/[^a-z0-9]+/).filter(t => t !== "");
	if (tokens.length === 0)
		return -1;
	var total = 0;
	for (var i = 0; i < tokens.length; i++) {
		var s = _tokenWordScore(words, tokens[i], false);
		if (s === -1)
			return -1;
		total += s;
	}
	return total;
}

// The items that score (scoreOf(item) !== -1), best first; equals by `tie`,
// or else in their own order (V4's sort is not stable).
function rank(items, scoreOf, tie) {
	var scored = [];
	for (var i = 0; i < items.length; i++) {
		var s = scoreOf(items[i]);
		if (s !== -1)
			scored.push({ score: s, order: i, item: items[i] });
	}
	scored.sort((a, b) => a.score - b.score || (tie ? tie(a.item, b.item) : 0) || a.order - b.order);
	return scored.map(x => x.item);
}

// A desktop entry: its name, then what kind of app it is, its keywords, its
// id and its comment.
function appScore(entry, q) {
	return matchScore([
		[entry.name, 0],
		[entry.genericName, 3],
		[(entry.keywords || []).join(" "), 6],
		[entry.id, 9],
		[entry.comment, 12]
	], q);
}

// A special workspace or a command, on appScore's scale: its name, then its
// description and its keywords.
function itemScore(item, q) {
	return matchScore([[item.label, 0], [item.subtitle, 3], [item.keywords, 6]], q);
}

// A setting: every word typed matches somewhere ("blur passes"), the best fields first;
// `desc` also looks in what it does.
function settingScore(e, q, desc) {
	var total = 0;
	for (const word of q.trim().split(/\s+/)) {
		var s = matchScore([[e.label, 0], [e.name, 3], [e.group, 5], [desc ? e.desc : "", 8], [e.keywords || "", 8]], word);
		if (s === -1)
			return -1;
		total += s;
	}
	return total;
}

// What a formula may call, by the name it is typed with.
var functions = {
	sqrt: "Math.sqrt", cbrt: "Math.cbrt", abs: "Math.abs", round: "Math.round", floor: "Math.floor", ceil: "Math.ceil",
	sin: "Math.sin", cos: "Math.cos", tan: "Math.tan", asin: "Math.asin", acos: "Math.acos", atan: "Math.atan",
	ln: "Math.log", log: "Math.log10", log2: "Math.log2", exp: "Math.exp", pi: "Math.PI", e: "Math.E"
};

// "2+2", "15% * 80", "1,5 x 4", "sqrt(2)", "2 pi": arithmetic and the functions above, at
// once, or null.
function calculate(raw) {
	var s = (raw || "").trim();
	if (s.startsWith("="))
		s = s.substring(1).trim();
	if (s === "")
		return null;
	if (!/^[0-9a-z+\-*/^().,% ÷]+$/i.test(s))
		return null;
	s = s.replace(/(\d),(\d)/g, "$1.$2");
	if (s.indexOf(",") !== -1)
		return null;
	s = s.replace(/÷/g, "/").replace(/(\d)\s*[xX]\s*(?=[\d(])/g, "$1*");
	// Words only of the list: "sqrt", not a name of an app.
	var words = s.match(/[a-z]+/gi) ?? [];
	if (words.some(w => !(w.toLowerCase() in functions)))
		return null;
	// "2pi", "2 sqrt(2)", "(1+1)(2)": side by side is times.
	s = s.replace(/(\d|\))\s*(?=[a-z(])/gi, "$1*");
	if (!/[+\-*/^%(]/.test(s))
		return null;
	s = s.replace(/[a-z]+/gi, w => functions[w.toLowerCase()]);
	s = s.replace(/\^/g, "**");
	s = s.replace(/(\d+(?:\.\d+)?)%/g, "($1/100)");

	try {
		var res = new Function("return (" + s + ")")();
		if (typeof res === "number" && isFinite(res))
			return String(Math.round(res * 1e10) / 1e10);
	} catch (e) {
		return null;
	}
	return null;
}

var DURATION_UNITS = {
	h: 3600, hr: 3600, hrs: 3600, hour: 3600, hours: 3600,
	m: 60, min: 60, mins: 60, minute: 60, minutes: 60,
	s: 1, sec: 1, secs: 1, second: 1, seconds: 1
};
var DURATION_TOKEN_RE = /(\d+)\s*([a-z]*)/g;

// "25", "15 min", "1h 30", "2m30", "90 sec": seconds, or 0.
// Trailing bare number after minutes is seconds; otherwise minutes.
function parseDurationSeconds(text) {
	var spec = (text || "").trim().toLowerCase();
	if (spec === "")
		return 0;
	var secs = 0;
	var prevUnit = 0;
	var consumed = 0;
	DURATION_TOKEN_RE.lastIndex = 0;
	var part;
	while ((part = DURATION_TOKEN_RE.exec(spec)) !== null) {
		if (spec.slice(consumed, part.index).trim() !== "")
			return 0;
		consumed = DURATION_TOKEN_RE.lastIndex;
		var n = parseInt(part[1], 10);
		var rawUnit = part[2];
		var mult;
		if (rawUnit !== "") {
			mult = DURATION_UNITS[rawUnit];
			if (!mult)
				return 0;
		} else {
			if (spec.slice(consumed).trim() !== "" || prevUnit === 1)
				return 0;
			mult = prevUnit === 60 ? 1 : 60;
		}
		secs += n * mult;
		prevUnit = mult;
	}
	return consumed === spec.length ? secs : 0;
}

// "timer 25", "/timer 1h 30", "timer 2m30", "timer 90s": seconds, or 0.
function timerSeconds(raw) {
	var m = /^\/?timer\s+(.+)$/i.exec((raw || "").trim());
	return m ? parseDurationSeconds(m[1]) : 0;
}

// "focus 15 min", "/focus 1h 30", "focus 25", "focus 90s": seconds, or 0.
function focusSeconds(raw) {
	var m = /^\/?focus\s+(.+)$/i.exec((raw || "").trim());
	return m ? parseDurationSeconds(m[1]) : 0;
}

function spokenDuration(secs) {
	var h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s = secs % 60;
	return [h ? h + " h" : "", m ? m + " min" : "", s ? s + " s" : ""].filter(x => x).join(" ");
}
