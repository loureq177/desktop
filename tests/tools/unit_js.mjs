#!/usr/bin/env node
// Unit tests for Quickshell JS modules (Search.js, WeatherModel.js, SettingsModel.js, AudioModel.js, Input.js, CommandQueue.js).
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

if (process.argv[3] === "--dump-settings-lua") {
	const outDir = process.argv[4];
	const ctx = loadQmlJs("SettingsModel.js");
	fs.writeFileSync(path.join(outDir, "settings.lua"), ctx.formatTable("-- test\n", {
		"general:layout": '"dwindle"', "input:sensitivity": "-0.5", "misc:vrr": "1",
	}, true));
	fs.writeFileSync(path.join(outDir, "displays.lua"), ctx.formatTable("-- test\n", {
		'desc:Monitor "A"': { mode: "2560x1440@144.00", scale: 1.25, vrr: 2 },
		"eDP-1": { mode: "1920x1080@60.00", scale: 1, transform: 0 },
	}, false));
	process.exit(0);
}

const same = (a, b) => assert.deepEqual(JSON.parse(JSON.stringify(a)), b);

let passed = 0;
function test(name, fn) {
	fn();
	passed++;
}

// --- Search.js ---------------------------------------------------------------
const Search = loadQmlJs("Search.js");

test("Search.fieldScore handles prefix, word boundary, substring, Unicode letters, and 1-char rule", () => {
	assert.equal(Search.fieldScore("Firefox", "fire"), 0);
	assert.equal(Search.fieldScore("Web Browser", "bro"), 1);
	assert.equal(Search.fieldScore("Café résumé", "rés"), 1);
	assert.equal(Search.fieldScore("Firefox", "fox"), 2);
	// Single-letter queries match prefix or word start, never middle substring.
	assert.equal(Search.fieldScore("Firefox", "f"), 0);
	assert.equal(Search.fieldScore("Web Browser", "b"), 1);
	assert.equal(Search.fieldScore("Firefox", "x"), -1);
	assert.equal(Search.fieldScore("", "a"), -1);
	assert.equal(Search.fieldScore("Firefox", ""), -1);
});

test("Search.matchScore respects field weights, single-letter name-only filter, and multi-word queries", () => {
	const fields = [["Ghostty", 0], ["Terminal Emulator", 3], ["shell console", 6]];
	assert.equal(Search.matchScore(fields, ""), 0);
	assert.equal(Search.matchScore(fields, "g"), 0);
	assert.equal(Search.matchScore(fields, "t"), -1); // 1-char ignores weight > 0
	assert.equal(Search.matchScore(fields, "term"), 3);
	assert.equal(Search.matchScore(fields, "con"), 7); // weight 6 + word-start 1
	assert.ok(Search.matchScore([["Record screen", 0], ["microphone audio", 6]], "record mic") > 0);
	assert.equal(Search.matchScore([["Record screen", 0], ["microphone audio", 6]], "record missing"), -1);
	assert.ok(Search.fieldScore("smiling face", "smile") >= 0);
});

test("Search.emojiScore matches exact, prefix, Damerau-Levenshtein typos/inflections, and avoids 2-char noise", () => {
	assert.equal(Search.emojiScore("grinning face smile happy", "smile"), 0);
	assert.ok(Search.emojiScore("slightly_smiling_face slightly smiling face", "smile") > 0);
	assert.ok(Search.emojiScore("grinning face smile happy", "smiel") > 0);
	assert.ok(Search.emojiScore("writing_hand writing hand", "write") < Search.emojiScore("white_heart white heart", "write"));
	assert.equal(Search.emojiScore("ok_hand ok hand", "ok"), 0);
	assert.equal(Search.emojiScore("broken_heart broken heart", "ok"), -1);
	assert.ok(Search.emojiScore("smile_cat grinning cat with smiling eyes", "cat smile") >= 0);
	assert.equal(Search.emojiScore("slightly smiling face", "cat smile"), -1);
	// Fuzzy subsequence & typo tolerance in fieldScore too.
	assert.ok(Search.fieldScore("Google Calendar", "gcal") >= 3);
	assert.ok(Search.fieldScore("Bluetooth", "bluetoth") >= 3);
	// "care" matches "Battery care" as a strong word-start (score 1), beating weak fuzzy command matches.
	assert.equal(Search.fieldScore("Battery care", "care"), 1);
	assert.ok(Search.fieldScore("Battery care", "care") < Search.fieldScore("Color picker", "care") || Search.fieldScore("Color picker", "care") === -1);
	// Unicode diacritic folding works across Latin locales.
	assert.equal(Search.fieldScore("Überblick", "uber"), 0);
	assert.equal(Search.fieldScore("Zürich", "zurich"), 0);
	assert.equal(Search.emojiScore("flag: São Tomé & Príncipe", "sao tome"), 0);
	// "smile" does not false-match unrelated longer words like "silence".
	assert.equal(Search.emojiScore("shushing face silence shushing_face quiet", "smile"), -1);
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

test("Search.timerSeconds and spokenDuration match home/.local/bin/timer", () => {
	assert.equal(Search.timerSeconds("timer 25"), 1500);
	assert.equal(Search.timerSeconds("/timer 1h 30"), 5400);
	assert.equal(Search.timerSeconds("timer 90s"), 90);
	assert.equal(Search.timerSeconds("timer 2m30"), 150);
	assert.equal(Search.timerSeconds("timer 2min30"), 150);
	assert.equal(Search.timerSeconds("timer 0"), 0);
	assert.equal(Search.timerSeconds("timer abc"), 0);
	assert.equal(Search.spokenDuration(150), "2 min 30 s");
	assert.equal(Search.spokenDuration(5400), "1 h 30 min");
});

// --- WeatherModel.js ---------------------------------------------------------
const Weather = loadQmlJs("WeatherModel.js");

test("WeatherModel parses nmcli Wi-Fi APs and reverse-geocoded city names", () => {
	const raw = [
		"02\\:00\\:00\\:00\\:00\\:01:92",
		"02\\:00\\:00\\:00\\:00\\:02:59",
		"02\\:00\\:00\\:00\\:00\\:01:80",
		"invalid:50",
		"",
	].join("\n");
	same(Weather.parseWifiAps(raw), [
		{ macAddress: "02:00:00:00:00:01", signalStrength: -54 },
		{ macAddress: "02:00:00:00:00:02", signalStrength: -70 },
	]);
	assert.equal(Weather.parseReverseCity({ city: "Springfield", locality: "Springfield" }), "Springfield");
	assert.equal(Weather.parseReverseCity({ address: { town: "Rivertown" } }), "Rivertown");
	assert.equal(Weather.parseReverseCity(null), "");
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

// --- Input.js (list navigation) ----------------------------------------------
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

// --- SettingsModel.js --------------------------------------------------------
const SettingsModel = loadQmlJs("SettingsModel.js");

test("SettingsModel quotes, formats, and round-trips flat, raw, and nested Lua tables", () => {
	assert.equal(SettingsModel.quote('a "b" \\c\nd'), '"a \\"b\\" \\\\c\\nd"');
	assert.equal(SettingsModel.unquote('"a \\"b\\" \\\\c\\nd"'), 'a "b" \\c\nd');
	assert.equal(SettingsModel.literal(true), "true");
	assert.equal(SettingsModel.literal(-1.5), "-1.5");
	assert.equal(SettingsModel.literal('hi "there"'), '"hi \\"there\\""');

	const raw = { "general:layout": '"dwindle"', "input:sensitivity": "-0.5", "misc:vrr": "1" };
	const rawLua = SettingsModel.formatTable("-- header\n", raw, true);
	same(SettingsModel.parseTable(rawLua, true), raw);

	const nested = {
		'desc:Monitor "A"': { mode: "2560x1440@144.00", scale: 1.25, vrr: 2, active: true },
		"eDP-1": { mode: "1920x1080@60.00", scale: 1, transform: 0 },
		[SettingsModel.layoutKey(["desc:Monitor B", "desc:Panel A"])]: {
			"desc:Panel A": "0x360",
			"desc:Monitor B": "1920x0",
		},
	};
	assert.equal(SettingsModel.layoutKey(["desc:B", "desc:A"]), "layout:desc:A|desc:B");
	assert.equal(SettingsModel.isLayoutKey("layout:desc:A|desc:B"), true);
	assert.equal(SettingsModel.isLayoutKey("desc:A"), false);
	const nestedLua = SettingsModel.formatTable("-- displays\n", nested, false);
	same(SettingsModel.parseTable(nestedLua, false), nested);
	// Tolerates missing trailing commas on the last field.
	same(SettingsModel.parseTable('return {\n\t["a"] = { x = 1, y = "ok" }\n}\n', false), { a: { x: 1, y: "ok" } });

	assert.equal(SettingsModel.luaTree("decoration:blur:passes", "3"), '{ ["decoration"] = { ["blur"] = { ["passes"] = 3 } } }');
	const mon = { name: "DP-1", description: "Monitor B", width: 2560, height: 1440, refreshRate: 60, x: 0, y: 0, scale: 1, transform: 0 };
	assert.equal(
		SettingsModel.monitorCall(mon, { "desc:Monitor B": { vrr: 2 } }, { scale: 1.25 }),
		'hl.monitor({ output = "desc:Monitor B", mode = "2560x1440@60.00", position = "0x0", scale = 1.25, transform = 0, vrr = 2 })'
	);
});

test("SettingsModel parses idle.conf, XKB layouts, and display 1/120 scales", () => {
	const idleText = SettingsModel.formatIdle({ lock: 300, dim: 180 });
	same(SettingsModel.parseIdle(idleText), { dim: 180, lock: 300 });

	const xkb = "! model\n  pc105  PC\n! layout\n  pl  Polish\n  us  English (US)\n! variant\n  foo  Bar\n";
	same(SettingsModel.parseXkbLayouts(xkb), [
		{ label: "English (US)", value: "us" },
		{ label: "Polish", value: "pl" },
	]);

	const scales1080 = SettingsModel.scales({ width: 1920, height: 1080 });
	assert.ok(scales1080.includes(0.5));
	assert.ok(scales1080.includes(0.75));
	assert.ok(scales1080.includes(0.8));
	assert.ok(scales1080.includes(1));
	assert.ok(scales1080.includes(1.25));
	assert.ok(scales1080.includes(1.5));
	assert.ok(scales1080.every((s) => Number.isInteger(Math.round((1920 / s) * 1e6) / 1e6)));
	assert.equal(SettingsModel.displayName({ name: "eDP-1", make: "BOE", model: "X" }), "Built-in display");
	assert.equal(SettingsModel.displayName({ name: "DP-1", make: "LG", model: "UltraFine" }), "LG UltraFine");
});

test("SettingsModel formats, parses, clamps, steps, and describes settings entries", () => {
	const col = { kind: "color", source: "hyprland", section: "advanced", name: "general:col", value: "ff388bfd", defaultValue: "ee33ccff", desc: "Border" };
	assert.equal(SettingsModel.display(col), "rgba(388bfdff)");
	assert.equal(SettingsModel.inputText(col), "rgba(388bfdff)");
	assert.equal(SettingsModel.swatch(col), "#ff388bfd");
	assert.ok(SettingsModel.describe(col).includes("general:col"));
	assert.ok(SettingsModel.describe(col).includes("default rgba(33ccffee)"));

	const num = { kind: "float", min: 0, max: 1, step: 0.1, unit: "%", value: 0.5 };
	assert.equal(SettingsModel.display(num), "50%");
	assert.equal(SettingsModel.parse(num, "0,75"), 0.75);
	assert.equal(SettingsModel.parse(num, "1.5"), undefined);
	assert.equal(SettingsModel.stepped(num, 1), 0.6);
	assert.equal(SettingsModel.stepped({ kind: "float", min: 0, max: 1, step: 0.5, value: 0.8 }, 1), 1);
	assert.equal(SettingsModel.stepped({ kind: "bool", value: false }, 1), true);
});

test("SettingsModel handles 2D monitor arrangement overlap, touching, gaps, stops, magnetic snapping, and normalization", () => {
	const a = { output: "eDP-1", x: 0, y: 0, w: 1920, h: 1080 };
	const b = { output: "DP-1", x: 1920, y: 0, w: 2560, h: 1440 };
	const gap = { output: "DP-1", x: 2000, y: 0, w: 2560, h: 1440 };
	assert.equal(SettingsModel.overlaps(a, b), false);
	assert.equal(SettingsModel.touching(a, b), true);
	assert.equal(SettingsModel.apart([a, b]), false);
	assert.equal(SettingsModel.apart([a, gap]), true);
	assert.equal(SettingsModel.layoutValid([a, b]), true);
	assert.equal(SettingsModel.layoutValid([a, gap]), false);
	assert.equal(SettingsModel.layoutValid([a, { output: "DP-1", x: 100, y: 0, w: 1920, h: 1080 }]), false);

	// 4 monitors forming 2 disconnected pairs must still report apart = true.
	const p1 = { output: "M1", x: 0, y: 0, w: 1920, h: 1080 };
	const p2 = { output: "M2", x: 1920, y: 0, w: 1920, h: 1080 };
	const p3 = { output: "M3", x: 5000, y: 0, w: 1920, h: 1080 };
	const p4 = { output: "M4", x: 6920, y: 0, w: 1920, h: 1080 };
	assert.equal(SettingsModel.apart([p1, p2, p3, p4]), true);

	// canPlace rejects both overlaps and gaps.
	assert.equal(SettingsModel.canPlace([a, b], 0, 0, 360), true);
	assert.equal(SettingsModel.canPlace([a, b], 0, 100, 0), false);
	assert.equal(SettingsModel.canPlace([a, b], 0, -200, 0), false);

	// moveStop slides along shared edges and jumps cleanly to adjacent edges across axes (never leaves a gap).
	same(SettingsModel.moveStop([a, b], 0, 0, 1), { x: 0, y: 360 });
	const left = { output: "DP-6", x: 0, y: 0, w: 1920, h: 1080 };
	const right = { output: "DP-5", x: 1920, y: 0, w: 1920, h: 1080 };
	same(SettingsModel.moveStop([left, right], 1, 0, 1), { x: 0, y: 1080 });
	same(SettingsModel.moveStop([left, right], 1, 0, -1), { x: 0, y: -1080 });

	// snapped pulls both overlapping and gapped drops flush to the nearest valid neighbor edge.
	same(SettingsModel.snapped([a, b], 0, 10, 5, 15), { x: 0, y: 0 });
	same(SettingsModel.snapped([a, b], 0, 30, 5, 15), { x: 0, y: 0 });
	same(SettingsModel.snapped([a, b], 0, -300, 100, 15), { x: 0, y: 100 });
	same(SettingsModel.normalizePlaces([{ output: "eDP-1", x: -1920, y: 360 }, { output: "DP-1", x: 0, y: 0 }]), {
		"eDP-1": "0x360",
		"DP-1": "1920x0",
	});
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

// --- AudioModel.js -----------------------------------------------------------
const AudioModel = loadQmlJs("AudioModel.js");

const mkStream = (id, name, props = {}, extra = {}) => ({
	id,
	name,
	audio: {},
	isStream: true,
	isSink: true,
	ready: true,
	properties: props,
	...extra,
});

test("AudioModel hard-ignores non-playback nodes, system/event roles, and loopback/UI utilities", () => {
	assert.equal(AudioModel.isHardIgnored(null), true);
	assert.equal(AudioModel.isHardIgnored({ id: 1, name: "sink", audio: {}, isStream: false, isSink: true }), true);
	assert.equal(AudioModel.isHardIgnored({ id: 2, name: "mic", audio: {}, isStream: true, isSink: false }), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(3, "bell", { "media.role": "Notification" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(4, "ping", { "media.role": "event" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(5, "warn", { "media.role": "alert" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(6, "spk", { "media.role": "test" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(61, "acc", { "media.role": "accessibility" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(62, "app-chime", { "media.name": "Notification sound" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(63, "app-bell", { "media.name": "Bell" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(64, "generic-stream", { "media.role": "stream" })), false);
	assert.equal(AudioModel.hasIntrinsicMediaRole(mkStream(64, "generic-stream", { "media.role": "stream" })), false);
	assert.equal(AudioModel.isHardIgnored(mkStream(7, "pw-play", { "application.name": "pw-play" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(8, "quickshell-peak", { "application.process.binary": "quickshell" })), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(9, "obs-loopback", {})), true);
	assert.equal(AudioModel.isHardIgnored(mkStream(10, "AppA", { "application.name": "AppA", "application.process.binary": "appa" })), false);
});

test("AudioModel rejects unlabeled transient app chimes while admitting media roles, MPRIS, calls, and qualified streams", () => {
	const appChime = mkStream(69, "AppA", {
		"application.name": "AppA",
		"application.process.binary": "appa",
		"application.process.id": "1001",
		"media.name": "Playback",
	});
	const unready = mkStream(70, "AppA", {}, { ready: false });
	const player = mkStream(81, "music", { "application.name": "MusicPlayer", "media.role": "Music" });
	const browser = mkStream(134, "BrowserA", { "application.name": "BrowserA", "application.process.binary": "browsera", "media.name": "Playback" });
	const call = mkStream(200, "VoiceApp", { "application.name": "VoiceApp", "application.process.binary": "voiceapp", "application.process.id": "1002" });
	const game = mkStream(201, "GameA", { "application.name": "GameA", "application.process.binary": "gamea" });
	const emptyMic = AudioModel.collectMicKeys([]);

	assert.equal(AudioModel.isQualifiedStream(unready, false, emptyMic, {}), false);
	assert.equal(AudioModel.isQualifiedStream(appChime, false, emptyMic, {}), false);

	assert.equal(AudioModel.isQualifiedStream(player, false, emptyMic, {}), true);
	assert.equal(AudioModel.isQualifiedStream(browser, true, emptyMic, {}), true);
	assert.equal(AudioModel.isQualifiedStream(browser, false, emptyMic, {}), false);

	const micGroups = [
		{ target: { isStream: true, name: "pw-record", properties: { "application.process.binary": "pw-record" } } },
		{ target: { isStream: true, name: "echo_cancel_capture", properties: {} } },
		{ target: { isStream: true, name: "effect_input.rnnoise", properties: {} } },
		{ target: { isStream: true, name: "VoiceApp input", properties: { "application.process.id": "1002", "application.process.binary": "voiceapp" } } },
	];
	const micNodes = AudioModel.micCaptureNodes(micGroups);
	assert.equal(micNodes.length, 1);
	const micKeys = AudioModel.collectMicKeys(micNodes);
	assert.equal(AudioModel.isQualifiedStream(call, false, micKeys, {}), true);
	assert.equal(AudioModel.isQualifiedStream(appChime, false, micKeys, {}), false);

	assert.equal(AudioModel.isQualifiedStream(game, false, emptyMic, {}), false);
	assert.equal(AudioModel.isQualifiedStream(game, false, emptyMic, { 201: true }), true);
});

test("AudioModel filters real output sink links and prunes departed qualified IDs", () => {
	const ids = { 81: true, 201: true };
	const realSink = { id: 74, name: "alsa_output.usb", isSink: true, isStream: false };
	const recordMix = { id: 90, name: "record_mix", isSink: true, isStream: false };
	const peakMon = { id: 91, name: "quickshell", isSink: false, isStream: true };

	assert.equal(AudioModel.isRealSinkLink({ source: { id: 81 }, target: realSink }, ids), true);
	assert.equal(AudioModel.isRealSinkLink({ source: { id: 81 }, target: recordMix }, ids), false);
	assert.equal(AudioModel.isRealSinkLink({ source: { id: 81 }, target: peakMon }, ids), false);
	assert.equal(AudioModel.isRealSinkLink({ source: { id: 999 }, target: realSink }, ids), false);

	assert.equal(AudioModel.pruneQualifiedIds({ 201: true }, [{ id: 201 }]), null);
	same(AudioModel.pruneQualifiedIds({ 201: true, 202: true }, [{ id: 201 }]), { 201: true });
	same(AudioModel.pruneQualifiedIds({ 202: true }, []), {});
});

test("AudioModel derives source class tokens, title hints, and PIDs from MPRIS, desktop entries, and PipeWire", () => {
	same(AudioModel.sourceTokens({
		identity: "BrowserA", desktopEntry: "browsera", startupClass: "browsera", binary: "browsera", appName: "BrowserA", execString: "/usr/bin/browsera %U",
	}), ["browsera"]);

	same(AudioModel.sourceTokens({
		identity: "MusicApp",
		desktopEntry: "com.example.Client",
		desktopId: "com.example.Client",
		startupClass: "musicapp",
		execString: "/usr/bin/flatpak run --branch=stable --arch=x86_64 --command=musicapp --file-forwarding com.example.Client @@u %U @@",
	}), ["musicapp", "com.example.client"]);
	same(AudioModel.sourceTokens({
		desktopEntry: "org.mozilla.firefox",
		execString: "/usr/bin/flatpak run --branch=stable org.mozilla.firefox",
	}), ["org.mozilla.firefox", "firefox"]);

	const chrome = AudioModel.sourceTokens({
		appName: "Chromium", binary: "chrome", execString: "env BAMF_DESKTOP_FILE_HINT=x /usr/bin/chromium %U",
	});
	assert.ok(chrome.includes("chrome"));
	assert.ok(chrome.includes("chromium"));
	assert.ok(!chrome.includes("env"));

	same(AudioModel.sourceTitleHints("Sample Track Title", { "media.name": "Playback" }), ["Sample Track Title"]);
	same(AudioModel.sourceTitleHints("", { "media.name": "Playback" }), []);
	same(AudioModel.sourceTitleHints("", { "media.name": "ALSA plug-in [mpv]" }), []);
	same(AudioModel.sourceTitleHints("ABC", undefined), ["ABC"]);
	same(AudioModel.sourceTitleHints("x", { "media.name": "Song\nName" }), ["Song Name"]);

	same(AudioModel.sourcePids("org.mpris.MediaPlayer2.chromium.instance1001", { "application.process.id": "1002" }), ["1002", "1001"]);
	same(AudioModel.sourcePids("org.mpris.MediaPlayer2.musicapp", {}), []);
	same(AudioModel.sourcePids("org.mpris.MediaPlayer2.musicapp.instance0", { "application.process.id": "abc" }), []);
	assert.equal(AudioModel.isBrowserPlayer("org.mpris.MediaPlayer2.chromium.instance1001"), true);
	assert.equal(AudioModel.isBrowserPlayer("org.mpris.MediaPlayer2.firefox.instance_1_2"), true);
	assert.equal(AudioModel.isBrowserPlayer("org.mpris.MediaPlayer2.musicapp"), false);
	assert.equal(AudioModel.isBrowserPlayer("org.mpris.MediaPlayer2.chromiumfoo"), false);
	assert.equal(AudioModel.isBrowserPlayer(""), false);
	same(AudioModel.sourcePids("org.mpris.MediaPlayer2.foo.instance123_bus", { "application.process.id": "123" }), ["123"]);
});

test("AudioModel.specialMatches maps sources to configured specials without hardcoded names", () => {
	const player = {
		identity: "MusicApp", desktopEntry: "musicapp", desktopId: "com.example.client", entryId: "com.example.client", entryName: "musicapp",
		appName: "MusicApp", binary: "musicapp", streamTitle: "MusicApp", tokens: ["musicapp", "com.example.client"],
	};
	const browser = {
		identity: "BrowserA", desktopEntry: "browsera", desktopId: "browsera", entryId: "browsera", entryName: "browsera",
		appName: "BrowserA", binary: "browsera", streamTitle: "BrowserA", tokens: ["browsera"],
	};
	const music = { name: "music", app: "MusicApp", title: "Music", player: "musicapp", desktop: "com.example.Client" };
	const messages = { name: "messages", app: "ChatApp", title: "Messages" };

	assert.equal(AudioModel.specialMatches(music, player), true);
	assert.equal(AudioModel.specialMatches(messages, player), false);
	assert.equal(AudioModel.specialMatches(music, browser), false);
	assert.equal(AudioModel.specialMatches(messages, browser), false);
	assert.equal(AudioModel.specialMatches(messages, { tokens: ["chatapp"], appName: "ChatApp", streamTitle: "ChatApp", binary: "" }), true);

	const mismatched = Object.assign({}, player, { desktopEntry: "other", desktopId: "other.app", entryId: "other.app", tokens: ["other"] });
	assert.equal(AudioModel.specialMatches(music, mismatched), false);

	assert.equal(AudioModel.specialMatches({ name: "mpv", title: "Video" }, { appName: "mpv", streamTitle: "mpv", binary: "mpv", tokens: ["mpv"] }), true);
	assert.equal(AudioModel.specialMatches({ name: "mpv" }, { appName: "other", streamTitle: "other", binary: "other", tokens: ["other"] }), false);
});

test("SettingsModel gates performance profile on battery/degradation and cycles cleanly", () => {
	// Laptop on battery: skips performance (matches hardware Fn+Q).
	const onBat = SettingsModel.powerProfileOrder(true, true, false, false);
	same(onBat, ["power-saver", "balanced"]);
	assert.equal(SettingsModel.nextPowerProfile("balanced", onBat), "power-saver");
	assert.equal(SettingsModel.nextPowerProfile("power-saver", onBat), "balanced");
	// If unplugged while in performance, cycling drops cleanly to power-saver.
	assert.equal(SettingsModel.nextPowerProfile("performance", onBat), "power-saver");

	// Laptop plugged in (not degraded): includes performance.
	const onAc = SettingsModel.powerProfileOrder(true, true, true, false);
	same(onAc, ["power-saver", "balanced", "performance"]);
	assert.equal(SettingsModel.nextPowerProfile("power-saver", onAc), "balanced");
	assert.equal(SettingsModel.nextPowerProfile("balanced", onAc), "performance");
	assert.equal(SettingsModel.nextPowerProfile("performance", onAc), "power-saver");

	// Thermal/lap degradation excludes performance even on AC.
	same(SettingsModel.powerProfileOrder(true, true, true, true), ["power-saver", "balanced"]);

	// Desktop PC (no battery) with performance support includes performance.
	same(SettingsModel.powerProfileOrder(true, false, false, false), ["power-saver", "balanced", "performance"]);
	same(SettingsModel.powerProfileOrder(false, false, false, false), ["power-saver", "balanced"]);
});

// --- NightLightModel.js ------------------------------------------------------
const NightLight = loadQmlJs("NightLightModel.js");

test("NightLightModel validates clocks, schedule windows, smoothstep ramp, and hyprsunset.conf", () => {
	assert.equal(NightLight.padClock("7:5"), "07:05");
	assert.equal(NightLight.padClock("21:00"), "21:00");
	assert.equal(NightLight.padClock("24:00"), "");
	assert.equal(NightLight.padClock("12:60"), "");

	assert.equal(NightLight.kelvinFor(0, 5500, 2500), 5500);
	assert.equal(NightLight.kelvinFor(100, 5500, 2500), 2500);
	assert.equal(NightLight.kelvinFor(50, 5500, 2500), 4000);

	// Midnight-wrapping schedule: night 21:00 -> day 07:00, 15s pre-ramp.
	assert.equal(NightLight.isNightWindow(new Date(2026, 0, 1, 20, 59, 44), "21:00", "07:00", 15), false);
	assert.equal(NightLight.isNightWindow(new Date(2026, 0, 1, 20, 59, 45), "21:00", "07:00", 15), true);
	assert.equal(NightLight.isNightWindow(new Date(2026, 0, 2, 2, 0, 0), "21:00", "07:00", 15), true);
	assert.equal(NightLight.isNightWindow(new Date(2026, 0, 2, 6, 59, 45), "21:00", "07:00", 15), false);

	assert.equal(NightLight.nextRampMs(new Date(2026, 0, 1, 20, 59, 40, 0), "21:00", "07:00", 15), 5000);
	same(NightLight.rampKelvin(6000, 3500, 0, 15000), { done: false, kelvin: 6000 });
	same(NightLight.rampKelvin(6000, 3500, 7500, 15000), { done: false, kelvin: 4750 });
	same(NightLight.rampKelvin(6000, 3500, 15000, 15000), { done: true, kelvin: 3500 });

	const cfgText = NightLight.formatConfig("07:00", "21:30", 3400);
	same(NightLight.parseConfig(cfgText), { kelvin: 3400, dayStart: "07:00", nightStart: "21:30" });
});

// --- NotificationModel.js ----------------------------------------------------
const NotifModel = loadQmlJs("NotificationModel.js");

test("NotificationModel groups history, compares actions, and picks dismiss neighbors", () => {
	const fakeListModel = items => ({ count: items.length, get: i => items[i] });
	const actions = fakeListModel([{ identifier: "reply", text: "Reply" }]);
	assert.equal(NotifModel.actionsEqual(actions, [{ identifier: "reply", text: "Reply" }]), true);
	assert.equal(NotifModel.actionsEqual(actions, [{ identifier: "open", text: "Open" }]), false);

	const grouped = NotifModel.groupHistory(fakeListModel([
		{ nid: 1, appName: "Mail", summary: "s1", body: "", urgency: 1, image: "", appIcon: "", desktopEntry: "", actions, time: 10 },
		{ nid: 2, appName: "Chat", summary: "s2", body: "", urgency: 1, image: "", appIcon: "", desktopEntry: "", actions: [], time: 9 },
		{ nid: 3, appName: "Mail", summary: "s3", body: "", urgency: 1, image: "", appIcon: "", desktopEntry: "", actions: [], time: 8 },
	]));
	same(grouped.order, ["Mail", "Chat"]);
	assert.equal(grouped.byApp.Mail.length, 2);
	same(grouped.byApp.Mail[0].actions, [{ identifier: "reply", text: "Reply" }]);

	const vis = [
		{ nid: 10, appName: "Mail" },
		{ nid: 11, appName: "Mail" },
		{ nid: 20, appName: "Chat" },
	];
	assert.equal(NotifModel.pickNeighborBeforeDismiss(vis, 10, 10), 11);
	assert.equal(NotifModel.pickNeighborBeforeDismiss(vis, 20, 20), 11);
	assert.equal(NotifModel.pickNeighborBeforeDismiss([{ nid: 10, appName: "Mail" }], 10, 10), 0);
	assert.equal(NotifModel.pickNeighborBeforeDismissApp(vis, "Mail"), 20);
	assert.equal(NotifModel.pickNeighborBeforeDismissApp(vis, "Chat"), 11);
});

// --- HalIpcModel.js ----------------------------------------------------------
const HalIpcModel = loadQmlJs("HalIpcModel.js");

test("HalIpcModel parses booleans, relative numbers, toggles, lookups, and filters", () => {
	assert.equal(HalIpcModel.parseBool("ON"), true);
	assert.equal(HalIpcModel.parseBool("0"), false);
	assert.equal(HalIpcModel.parseBool("maybe"), null);

	assert.equal(HalIpcModel.parseRelativeNumber("+15", 50, 0, 100, false), 65);
	assert.equal(HalIpcModel.parseRelativeNumber("-80", 50, 0, 100, false), 0);
	assert.equal(HalIpcModel.parseRelativeNumber("120", 50, 0, 100, false), 100);
	assert.equal(HalIpcModel.parseRelativeNumber("bad", 50, 0, 100, false), null);

	let toggles = 0;
	assert.equal(HalIpcModel.applyBoolToggle("on", false, () => toggles++), true);
	assert.equal(toggles, 1);
	assert.equal(HalIpcModel.applyBoolToggle("on", true, () => toggles++), true);
	assert.equal(toggles, 1);
	assert.equal(HalIpcModel.applyBoolToggle("toggle", true, () => toggles++), true);
	assert.equal(toggles, 2);
	assert.equal(HalIpcModel.applyBoolToggle("bogus", true, () => toggles++), false);

	const devs = [{ value: 42, label: "Headphones" }, { value: 7, label: "HDMI Out" }];
	assert.equal(HalIpcModel.findByIdOrLabel(devs, "42", d => d.value, d => d.label).label, "Headphones");
	assert.equal(HalIpcModel.findByIdOrLabel(devs, "hdmi", d => d.value, d => d.label).value, 7);

	const apps = [{ id: "org.example.Editor", name: "Text Editor", comment: "Code" }, { id: "org.example.Mail", name: "Mail", comment: "" }];
	assert.equal(HalIpcModel.findDesktopEntry(apps, "mail", null).id, "org.example.Mail");
	assert.equal(HalIpcModel.findDesktopEntry(apps, "edit", null).id, "org.example.Editor");
	same(HalIpcModel.filterApps(apps, ["org.example.Mail"], "").map(a => [a.id, a.hidden]), [
		["org.example.Mail", true],
		["org.example.Editor", false],
	]);
	same(HalIpcModel.filterKeybinds([{ category: "Nav", action: "Focus", chord: "Super+H" }], "super+h").length, 1);
	same(HalIpcModel.extractActions([{ identifier: "a", text: "Act" }]), [{ id: "a", text: "Act" }]);
});

console.log(`unit_js: ${passed} tests passed`);
