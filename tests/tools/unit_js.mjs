#!/usr/bin/env node
// Unit tests for Quickshell JS modules (Search.js, WeatherModel.js, LuaStore.js, Input.js, CommandQueue.js).
// Zero external dependencies: uses Node's built-in assert + vm to evaluate QML JS libraries.

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const repo = path.resolve(process.argv[2] || ".");
const qs = path.join(repo, "home/.config/quickshell");

function loadQmlJs(relPath, globals = {}) {
	const full = path.join(qs, relPath);
	const raw = fs.readFileSync(full, "utf8");
	// Strip QML ".pragma library" directive while preserving line numbers.
	const source = raw.replace(/^\.pragma .*$/m, "");
	const ctx = vm.createContext({ Math, Date, JSON, String, Number, Array, Object, RegExp, parseFloat, isNaN, isFinite, ...globals });
	vm.runInContext(source, ctx, { filename: relPath });
	return ctx;
}

const same = (a, b) => assert.deepEqual(JSON.parse(JSON.stringify(a)), b);

let passed = 0;
function test(name, fn) {
	fn();
	passed++;
}

// --- Search.js ---------------------------------------------------------------
const Search = loadQmlJs("Search.js");

test("Search.fieldScore handles prefix, word boundary, substring, Polish letters, and 1-char rule", () => {
	assert.equal(Search.fieldScore("Firefox", "fire"), 0);
	assert.equal(Search.fieldScore("Google Chrome", "chr"), 1);
	assert.equal(Search.fieldScore("Zażółć gęślą", "gęś"), 1);
	assert.equal(Search.fieldScore("Firefox", "fox"), 2);
	// Single-letter queries match prefix or word start, never middle substring.
	assert.equal(Search.fieldScore("Firefox", "f"), 0);
	assert.equal(Search.fieldScore("Google Chrome", "c"), 1);
	assert.equal(Search.fieldScore("Firefox", "x"), -1);
	assert.equal(Search.fieldScore("", "a"), -1);
	assert.equal(Search.fieldScore("Firefox", ""), -1);
});

test("Search.matchScore respects field weights and single-letter name-only filter", () => {
	const fields = [["Ghostty", 0], ["Terminal Emulator", 3], ["shell console", 6]];
	assert.equal(Search.matchScore(fields, ""), 0);
	assert.equal(Search.matchScore(fields, "g"), 0);
	assert.equal(Search.matchScore(fields, "t"), -1); // 1-char ignores weight > 0
	assert.equal(Search.matchScore(fields, "term"), 3);
	assert.equal(Search.matchScore(fields, "con"), 7); // weight 6 + word-start 1
});

test("Search.rank preserves stable ordering and tie-breakers", () => {
	const items = [
		{ name: "Beta", freq: 1 },
		{ name: "Alpha", freq: 5 },
		{ name: "Gamma", freq: 5 },
		{ name: "Other", freq: 99 },
	];
	const ranked = Search.rank(
		items,
		(x) => (x.name === "Other" ? -1 : 1),
		(a, b) => b.freq - a.freq
	);
	same(
		ranked.map((x) => x.name),
		["Alpha", "Gamma", "Beta"]
	);
});

test("Search.settingScore requires all whitespace-separated words to match", () => {
	const entry = { label: "Blur passes", name: "decoration:blur:passes", group: "Look", desc: "Strength", keywords: "glass" };
	assert.ok(Search.settingScore(entry, "blur passes", true) >= 0);
	assert.equal(Search.settingScore(entry, "blur missing", true), -1);
	assert.equal(Search.settingScore(entry, "strength", false), -1);
	assert.ok(Search.settingScore(entry, "strength", true) >= 0);
});

test("Search.calculate evaluates arithmetic, units, functions, and rejects invalid/unsafe input", () => {
	assert.equal(Search.calculate("2+2"), "4");
	assert.equal(Search.calculate("= 10 * 5"), "50");
	assert.equal(Search.calculate("15% * 80"), "12");
	assert.equal(Search.calculate("1,5 x 4"), "6");
	assert.equal(Search.calculate("9 ÷ 3"), "3");
	assert.equal(Search.calculate("2^10"), "1024");
	assert.equal(Search.calculate("sqrt(16) + 1"), "5");
	assert.equal(Search.calculate("(1+1)(3)"), "6");
	assert.equal(Search.calculate("2 pi"), String(Math.round(2 * Math.PI * 1e10) / 1e10));
	assert.equal(Search.calculate("2 * pi"), String(Math.round(2 * Math.PI * 1e10) / 1e10));
	// Rejects plain words, non-expressions, division by zero, and code injection.
	assert.equal(Search.calculate("firefox"), null);
	assert.equal(Search.calculate("42"), null);
	assert.equal(Search.calculate("1/0"), null);
	assert.equal(Search.calculate("process.exit(1)"), null);
	assert.equal(Search.calculate("1,2,3"), null);
});

// --- WeatherModel.js ---------------------------------------------------------
const Weather = loadQmlJs("WeatherModel.js");

test("WeatherModel.parseLocationFile handles valid JSON, invalid JSON, and partial coords", () => {
	same(Weather.parseLocationFile('{"name":" Warsaw ","latitude":52.23,"longitude":21.01}'), {
		name: "Warsaw",
		latitude: 52.23,
		longitude: 21.01,
	});
	same(Weather.parseLocationFile("not json"), { name: "", latitude: null, longitude: null });
	same(Weather.parseLocationFile('{"name":"X","latitude":52}'), { name: "X", latitude: null, longitude: null });
});

test("WeatherModel parses current, hourly, daily, high/low, and chart points", () => {
	const report = {
		current: {
			temperature_2m: 14.6,
			apparent_temperature: 13.2,
			wind_speed_10m: 11.4,
			relative_humidity_2m: 62.7,
			weather_code: 1,
			is_day: 1,
		},
		hourly: {
			time: ["2026-12-02T12:00", "2026-12-02T13:00"],
			temperature_2m: [14.1, 16.2],
			weather_code: [1, 61],
			is_day: [1, 0],
			precipitation_probability: [10, 80],
		},
		daily: {
			time: ["2026-12-02", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"],
			temperature_2m_max: [16.4, 10.1, 11.2, 12.3, 13.4],
			temperature_2m_min: [4.2, 1.8, 2.1, 3.3, 4.4],
			weather_code: [0, 3, 61, 71, 95],
		},
	};
	same(Weather.parseOpenMeteoCurrent(report), {
		tempNum: "15",
		feelsLike: "13°",
		wind: "11 km/h",
		humidity: "63%",
		icon: "cloud-sun",
	});
	const hourly = Weather.parseOpenMeteoHourly(report);
	assert.equal(hourly.length, 2);
	assert.equal(hourly[0].time, "Now");
	assert.equal(hourly[1].time, "13:00");
	assert.equal(hourly[1].icon, "cloud-rain");
	assert.equal(hourly[1].pop, 80);

	same(Weather.parseTodayHighLow(report), { high: "16°", low: "4°" });

	const daily = Weather.parseOpenMeteoDaily(report, "2026-12-02");
	assert.equal(daily.length, 3);
	assert.equal(daily[0].date, "2026-12-03");
	assert.equal(daily[2].date, "2026-12-05");

	// Chart points: flat temps still use minimum 3-degree spread (no NaN / div-by-zero).
	same(Weather.chartPoints([], 40, 10, 100), []);
	const pts = Weather.chartPoints([{ temp: 10 }, { temp: 10 }], 40, 10, 100);
	assert.equal(pts[0].x, 20);
	assert.equal(pts[1].x, 60);
	assert.equal(pts[0].y, 10);
	assert.equal(pts[1].y, 10);
});

// --- ListNav.js --------------------------------------------------------------
const Qt = {
	Key_J: 74,
	Key_K: 75,
	Key_G: 71,
	Key_H: 72,
	Key_Q: 81,
	Key_Down: 100,
	Key_Up: 101,
	Key_Left: 102,
	Key_Escape: 103,
	Key_Backspace: 104,
	ShiftModifier: 1,
};
const ListNav = loadQmlJs("widgets/Input.js", { Qt });

test("ListNav.step, wrap, and back handle boundaries and modifiers", () => {
	assert.equal(ListNav.step({ key: Qt.Key_J, modifiers: 0 }, 5, 0), 1);
	assert.equal(ListNav.step({ key: Qt.Key_Down, modifiers: 0 }, 5, 4), 4);
	assert.equal(ListNav.step({ key: Qt.Key_K, modifiers: 0 }, 5, 0), 0);
	assert.equal(ListNav.step({ key: Qt.Key_G, modifiers: 0 }, 5, 3), 0);
	assert.equal(ListNav.step({ key: Qt.Key_G, modifiers: Qt.ShiftModifier }, 5, 1), 4);
	assert.equal(ListNav.step({ key: 999, modifiers: 0 }, 5, 1), -1);

	assert.equal(ListNav.wrap(0, -1, 4, false), 3);
	assert.equal(ListNav.wrap(0, -1, 4, true), 0); // held key stops at top
	assert.equal(ListNav.wrap(3, 1, 4, false), 0);
	assert.equal(ListNav.wrap(3, 1, 4, true), 3); // held key stops at bottom
	assert.equal(ListNav.wrap(0, 1, 0, false), 0);

	assert.equal(ListNav.back({ key: Qt.Key_Escape }), true);
	assert.equal(ListNav.back({ key: Qt.Key_H }), true);
	assert.equal(ListNav.back({ key: Qt.Key_J }), false);
});

// --- Pointer (Input.js) ------------------------------------------------------
const Pointer = loadQmlJs("widgets/Input.js");

test("Pointer tracks movement threshold, hold window, and pick/scrolling flags", () => {
	assert.equal(Pointer.moved(10, 10), false); // first sighting sets baseline
	assert.equal(Pointer.moved(10.2, 10.1), false); // sub-0.5px jitter ignored
	assert.equal(Pointer.moved(12, 10), true);

	Pointer.hold(5000);
	assert.equal(Pointer.moved(12, 10), false);
	assert.equal(Pointer.moved(50, 50), false); // held

	Pointer.setScrolling(true);
	assert.equal(Pointer.scrolling, true);
	Pointer.setScrolling(false);
	assert.equal(Pointer.scrolling, false);

	let seenPicking = false;
	Pointer.pick(() => {
		seenPicking = Pointer.picking;
	});
	assert.equal(seenPicking, true);
	assert.equal(Pointer.picking, false);

	// pick() resets flag even if callback throws
	assert.throws(() => {
		Pointer.pick(() => {
			throw new Error("boom");
		});
	});
	assert.equal(Pointer.picking, false);
});

// --- LuaStore.js -------------------------------------------------------------
const LuaStore = loadQmlJs("LuaStore.js");

test("LuaStore quotes, formats, and round-trips flat, raw, and nested tables", () => {
	assert.equal(LuaStore.quote('a "b" \\c\nd'), '"a \\"b\\" \\\\c\\nd"');
	assert.equal(LuaStore.unquote('"a \\"b\\" \\\\c\\nd"'), 'a "b" \\c\nd');
	assert.equal(LuaStore.literal(true), "true");
	assert.equal(LuaStore.literal(-1.5), "-1.5");
	assert.equal(LuaStore.literal('hi "there"'), '"hi \\"there\\""');

	const raw = { "general:layout": '"dwindle"', "input:sensitivity": "-0.5", "misc:vrr": "1" };
	const rawLua = LuaStore.formatTable("-- header\n", raw, true);
	same(LuaStore.parseTable(rawLua, true), raw);

	const nested = {
		'desc:LG "Ultra"': { mode: "2560x1440@144.00", scale: 1.25, vrr: 2, active: true },
		"eDP-1": { mode: "1920x1080@60.00", scale: 1, transform: 0 },
	};
	const nestedLua = LuaStore.formatTable("-- displays\n", nested, false);
	same(LuaStore.parseTable(nestedLua, false), nested);
	// Tolerates missing trailing commas on the last field.
	same(LuaStore.parseTable('return {\n\t["a"] = { x = 1, y = "ok" }\n}\n', false), { a: { x: 1, y: "ok" } });
});

// --- CommandQueue.js ---------------------------------------------------------
const CommandQueue = loadQmlJs("widgets/CommandQueue.js");

test("CommandQueue FIFO mode runs requests in order and clears busy when drained", () => {
	const st = CommandQueue.create("queue");
	assert.equal(CommandQueue.isBusy(st), false);

	const r1 = CommandQueue.submit(st, { argv: ["echo", "1"], stdin: "in1", done: () => "d1" });
	assert.equal(r1.action, "start");
	assert.equal(r1.entry.stdin, "in1");
	assert.equal(CommandQueue.isBusy(st), true);

	const r2 = CommandQueue.submit(st, { argv: ["echo", "2"], done: () => "d2" });
	assert.equal(r2.action, "queued");
	const r3 = CommandQueue.submit(st, { argv: ["echo", "3"] });
	assert.equal(r3.action, "queued");

	const f1 = CommandQueue.finish(st, r1.entry.gen, 0);
	assert.equal(f1.action, "start");
	assert.equal(f1.stale, false);
	assert.equal(f1.settled, false);
	assert.equal(f1.done(), "d1");
	same(f1.entry.argv, ["echo", "2"]);
	assert.equal(CommandQueue.isBusy(st), true);

	const f2 = CommandQueue.finish(st, f1.entry.gen, 0);
	assert.equal(f2.action, "start");
	assert.equal(f2.done(), "d2");
	same(f2.entry.argv, ["echo", "3"]);

	const f3 = CommandQueue.finish(st, f2.entry.gen, 0);
	assert.equal(f3.action, "idle");
	assert.equal(f3.settled, true);
	assert.equal(f3.settledCode, 0);
	assert.equal(CommandQueue.isBusy(st), false);
});

test("CommandQueue latest mode coalesces per key, supports '*', and preserves batch errors", () => {
	const st = CommandQueue.create("latest");
	const r1 = CommandQueue.submit(st, { argv: ["apply-ui", "--set=a=1"], key: "a" });
	assert.equal(r1.action, "start");

	// Distinct keys both stay queued; duplicate key keeps only the newest value.
	CommandQueue.submit(st, { argv: ["apply-ui", "--set=a=2"], key: "a" });
	CommandQueue.submit(st, { argv: ["apply-ui", "--set=b=1"], key: "b" });
	CommandQueue.submit(st, { argv: ["apply-ui", "--set=a=3"], key: "a" });

	// Earlier failure (code 2) must not be masked when later queued runs exit 0.
	const f1 = CommandQueue.finish(st, r1.entry.gen, 2);
	assert.equal(f1.action, "start");
	same(f1.entry.argv, ["apply-ui", "--set=b=1"]);

	// Wildcard "*" clears pending distinct keys.
	CommandQueue.submit(st, { argv: ["apply-ui", "--reset-all"], key: "*" });
	const f2 = CommandQueue.finish(st, f1.entry.gen, 0);
	assert.equal(f2.action, "start");
	same(f2.entry.argv, ["apply-ui", "--reset-all"]);

	const f3 = CommandQueue.finish(st, f2.entry.gen, 0);
	assert.equal(f3.action, "idle");
	assert.equal(f3.settled, true);
	assert.equal(f3.settledCode, 2);

	// Next fresh batch resets batchError back to 0.
	const rNext = CommandQueue.submit(st, { argv: ["apply-ui", "--set=c=1"], key: "c" });
	const fNext = CommandQueue.finish(st, rNext.entry.gen, 0);
	assert.equal(fNext.settledCode, 0);
});

test("CommandQueue replace mode and cancel suppress stale exits and start replacement", () => {
	const st = CommandQueue.create("replace");
	assert.equal(CommandQueue.cancel(st).action, "noop");

	const r1 = CommandQueue.submit(st, { argv: ["fd", "a"], done: () => "stale" });
	const r2 = CommandQueue.submit(st, { argv: ["fd", "ab"], done: () => "fresh" });
	assert.equal(r2.action, "kill");
	assert.equal(CommandQueue.isBusy(st), true);

	// Dying process exit is marked stale (done skipped), and immediately launches replacement.
	const f1 = CommandQueue.finish(st, r1.entry.gen, 15);
	assert.equal(f1.stale, true);
	assert.equal(f1.done, null);
	assert.equal(f1.action, "start");
	same(f1.entry.argv, ["fd", "ab"]);

	// Replacement completes normally without inheriting the killed run's exit code.
	const f2 = CommandQueue.finish(st, f1.entry.gen, 0);
	assert.equal(f2.stale, false);
	assert.equal(f2.done(), "fresh");
	assert.equal(f2.settled, true);
	assert.equal(f2.settledCode, 0);

	// Explicit cancel invalidates active run and suppresses settled on exit.
	const r3 = CommandQueue.submit(st, { argv: ["wifi", "join"], stdin: "secret\n" });
	assert.equal(CommandQueue.cancel(st).action, "kill");
	assert.equal(CommandQueue.isBusy(st), false);
	const f3 = CommandQueue.finish(st, r3.entry.gen, 15);
	assert.equal(f3.stale, true);
	assert.equal(f3.settled, false);
	assert.equal(f3.action, "idle");
});

console.log(`unit_js: ${passed} tests passed`);
