.pragma library

// What the launcher's search does with the text typed: matching names (the
// apps, the actions and the keys) and plain arithmetic.

// How well ql (lowercase) matches text: 0 when the text starts with it, 1 when
// one of its words does, 2 when it is anywhere in it (not for one letter), -1 when it is not.
function fieldScore(text, ql) {
	var h = (text || "").toLowerCase();
	if (h === "" || ql === "")
		return -1;
	// Most fields miss: one indexOf before the split, per key over hundreds of them.
	var at = h.indexOf(ql);
	if (at <= 0)
		return at;
	return h.split(/[^a-z0-9ąćęłńóśźż]+/).some(w => w.startsWith(ql)) ? 1 : ql.length > 1 ? 2 : -1;
}

// How well q matches fields [[text, weight], ...]: the first match's weight plus
// its fieldScore; lower is better, -1 none, 0 when nothing is typed. One letter: names only.
function matchScore(fields, q) {
	var ql = (q || "").toLowerCase().trim();
	if (ql === "")
		return 0;
	for (var i = 0; i < fields.length; i++) {
		if (ql.length === 1 && fields[i][1] > 0)
			continue;
		var s = fieldScore(fields[i][0], ql);
		if (s !== -1)
			return fields[i][1] + s;
	}
	return -1;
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

// "timer 25", "/timer 1h 30", "timer 2m30", "timer 90s": seconds, or 0.
// Matches home/.local/bin/timer: trailing number after m/min is seconds; otherwise minutes.
function timerSeconds(raw) {
	var m = /^\/?timer\s+(.+)$/i.exec((raw || "").trim());
	var spec = m ? m[1].toLowerCase().replace(/\s+/g, "") : "";
	if (/^\d+(m|min)\d+$/.test(spec))
		spec += "s";
	else if (/\d$/.test(spec))
		spec += "m";
	if (!/^(\d+(h|min|m|s))+$/.test(spec))
		return 0;
	var secs = 0, unit = { h: 3600, min: 60, m: 60, s: 1 }, re = /(\d+)(h|min|m|s)/g, part;
	while ((part = re.exec(spec)) !== null)
		secs += parseInt(part[1]) * unit[part[2]];
	return secs;
}

function spokenDuration(secs) {
	var h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s = secs % 60;
	return [h ? h + " h" : "", m ? m + " min" : "", s ? s + " s" : ""].filter(x => x).join(" ");
}
