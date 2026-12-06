.pragma library

// Shared serializer/parser for the flat Lua tables Quickshell writes for Hyprland
// (keys.lua, displays.lua, settings.lua).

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
	var lines = Object.keys(map).sort().map(k => {
		var v = map[k];
		var body = raw ? String(v) : "{ " + Object.keys(v).filter(f => v[f] !== undefined && v[f] !== null)
			.map(f => f + " = " + literal(v[f])).join(", ") + " }";
		return "\t[" + quote(k) + "] = " + body + ",";
	});
	return header + "return {\n" + lines.join("\n") + (lines.length > 0 ? "\n" : "") + "}\n";
}

// Parses a `return { ["k"] = ... }` Lua table. With `raw`, keeps values as raw Lua strings;
// otherwise parses `{ field = "str"|num|bool, ... }` subtables into JS objects.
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
		var re = /(\w+)\s*=\s*("(?:[^"\\]|\\.)*"|true|false|-?\d+(?:\.\d+)?)/g, f;
		while ((f = re.exec(body[1])) !== null) {
			var v = f[2];
			entry[f[1]] = v.startsWith('"') ? unquote(v) : v === "true" ? true : v === "false" ? false : Number(v);
		}
		found[key] = entry;
	}
	return found;
}
