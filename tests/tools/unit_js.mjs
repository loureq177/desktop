#!/usr/bin/env node
// Unit tests for Quickshell JS modules (Search.js, WeatherModel.js, SettingsModel.js, AudioModel.js, BatteryModel.js, Input.js, CommandQueue.js).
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
	// Unicode diacritic folding works across Latin locales (including non-NFD Polish ł/Ł).
	assert.equal(Search.fieldScore("Überblick", "uber"), 0);
	assert.equal(Search.fieldScore("Głośno", "glosno"), 0);
	assert.equal(Search.emojiScore("flag: São Tomé & Príncipe", "sao tome"), 0);
	// "smile" does not false-match unrelated longer words like "silence".
	assert.equal(Search.emojiScore("shushing face silence shushing_face quiet", "smile"), -1);
});

test("Search.emojiScore full-text description search over emojis.json for 'haha' and 'smile'", () => {
	const emojis = JSON.parse(fs.readFileSync(path.join(qs, "emojis.json"), "utf8"));

	const hahaHits = new Set(emojis.filter((it) => Search.emojiScore(it.k, "haha") !== -1).map((it) => it.e));
	const hahaInDesc = emojis.filter((it) => String(it.k || "").toLowerCase().includes("haha")).map((it) => it.e);
	assert.ok(hahaInDesc.length >= 5, "expected multiple laughing emojis with 'haha' in description");
	for (const e of hahaInDesc)
		assert.ok(hahaHits.has(e), `emoji ${e} has 'haha' in description but was missed`);
	for (const e of ["😃", "😄", "😆", "😂", "🤣"])
		assert.ok(hahaHits.has(e), `expected laughing emoji ${e} in 'haha' results`);

	const smileHits = new Set(emojis.filter((it) => Search.emojiScore(it.k, "smile") !== -1).map((it) => it.e));
	const smileInDesc = emojis.filter((it) => /\bsmil(e|ey|ing)/i.test(String(it.k || ""))).map((it) => it.e);
	assert.ok(smileInDesc.length >= 15, "expected smiling emojis in emojis.json");
	for (const e of smileInDesc)
		assert.ok(smileHits.has(e), `emoji ${e} has smile/smiling in description but was missed`);
	for (const e of ["😀", "😃", "😄", "😊", "🙂", "😁", "😅", "😸"])
		assert.ok(smileHits.has(e), `expected smiling emoji ${e} in 'smile' results`);
	assert.ok(!smileHits.has("🤫"), "shushing/silence emoji should not match 'smile'");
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

test("Search.appScore and itemScore prioritize name/label over metadata and keep 1-char focused", () => {
	const ghostty = { name: "Ghostty", genericName: "Terminal Emulator", keywords: ["shell", "zsh"], id: "com.mitchellh.ghostty", comment: "Fast terminal" };
	const code = { name: "Code", genericName: "Text Editor", keywords: ["ghost", "ide"], id: "code.desktop", comment: "Editor" };
	assert.equal(Search.appScore(ghostty, "ghost"), 0);
	assert.ok(Search.appScore(ghostty, "ghost") < Search.appScore(code, "ghost"));
	assert.equal(Search.appScore(ghostty, "t"), -1); // 1-char ignores genericName/keywords
	assert.ok(Search.appScore(ghostty, "term") >= 3);
	assert.equal(Search.appScore(ghostty, "nonexistent"), -1);

	const sound = { label: "Sound", subtitle: "Volume and media", keywords: "audio speaker" };
	const focus = { label: "Focus", subtitle: "Hold notifications", keywords: "sound dnd" };
	assert.equal(Search.itemScore(sound, "sound"), 0);
	assert.ok(Search.itemScore(sound, "sound") < Search.itemScore(focus, "sound"));
	assert.equal(Search.itemScore(sound, "a"), -1);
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

test("Search.timerSeconds, focusSeconds, and spokenDuration parse durations consistently", () => {
	assert.equal(Search.timerSeconds("timer 25"), 1500);
	assert.equal(Search.timerSeconds("timer 15 min"), 900);
	assert.equal(Search.timerSeconds("/timer 1h 30"), 5400);
	assert.equal(Search.timerSeconds("timer 90s"), 90);
	assert.equal(Search.timerSeconds("timer 2m30"), 150);
	assert.equal(Search.timerSeconds("timer 2min30"), 150);
	assert.equal(Search.timerSeconds("timer 0"), 0);
	assert.equal(Search.timerSeconds("timer abc"), 0);

	assert.equal(Search.focusSeconds("focus 15 min"), 900);
	assert.equal(Search.focusSeconds("focus 15 mins"), 900);
	assert.equal(Search.focusSeconds("focus 15 minute"), 900);
	assert.equal(Search.focusSeconds("focus 15 minutes"), 900);
	assert.equal(Search.focusSeconds("/focus 1h 30m"), 5400);
	assert.equal(Search.focusSeconds("focus 1h 30"), 5400);
	assert.equal(Search.focusSeconds("focus 1 hour"), 3600);
	assert.equal(Search.focusSeconds("focus 2 hours"), 7200);
	assert.equal(Search.focusSeconds("focus 90s"), 90);
	assert.equal(Search.focusSeconds("focus 90 sec"), 90);
	assert.equal(Search.focusSeconds("focus 25"), 1500);
	assert.equal(Search.focusSeconds("focus 2 min 30"), 150);
	assert.equal(Search.focusSeconds("focus 0"), 0);
	assert.equal(Search.focusSeconds("focus"), 0);
	assert.equal(Search.focusSeconds("focus abc"), 0);
	assert.equal(Search.focusSeconds("focus 15 30"), 0);
	assert.equal(Search.focusSeconds("focus 15 foo"), 0);
	assert.equal(Search.focusSeconds("focus 30s 15"), 0);
	assert.equal(Search.focusSeconds("timer 15 min"), 0);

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

test("Pointer tracks movement threshold, hold window, and pick re-entry safety", () => {
	assert.equal(Pointer.moved(10, 10), false); // first sighting sets baseline
	assert.equal(Pointer.moved(10.2, 10.1), false); // sub-0.5px jitter ignored
	assert.equal(Pointer.moved(12, 10), true);

	Pointer.hold(5000);
	assert.equal(Pointer.moved(12, 10), false);
	assert.equal(Pointer.moved(50, 50), false); // held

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

	const resolutions = [
		{ width: 1920, height: 1080 },
		{ width: 2560, height: 1440 },
		{ width: 2560, height: 1600 },
		{ width: 3440, height: 1440 },
		{ width: 3840, height: 2160 },
	];
	const expectedPercents = [50, 75, 80, 100, 105, 110, 115, 120, 125, 133, 140, 150, 160, 167, 175, 180, 200, 250, 300];
	for (const mon of resolutions) {
		const list = SettingsModel.scales(mon);
		assert.equal(list[0], 0.5);
		assert.equal(list[list.length - 1], 3);
		// Strictly ascending, exact N/120 wp_fractional_scale_v1 steps, and unique rounded % labels.
		const seenPct = new Set();
		for (let i = 0; i < list.length; i++) {
			const s = list[i];
			if (i > 0)
				assert.ok(s > list[i - 1], `scales not strictly ascending at ${i}`);
			assert.ok(Math.abs(s * 120 - Math.round(s * 120)) < 1e-9, `scale ${s} is not on the 1/120 grid`);
			const pct = Math.round(s * 100);
			assert.ok(!seenPct.has(pct), `duplicate scale label ${pct}%`);
			seenPct.add(pct);
		}
		for (const pct of expectedPercents)
			assert.ok(seenPct.has(pct), `${mon.width}x${mon.height} missing ${pct}% scale`);
	}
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

	const pct = { kind: "int", min: 0, max: 100, step: 3, unit: "%", value: 33 };
	assert.equal(SettingsModel.display(pct), "33%");
	assert.equal(SettingsModel.parse(pct, "50"), 50);
	assert.equal(SettingsModel.parse(pct, "101"), undefined);
	assert.equal(SettingsModel.stepped(pct, 1), 36);
	assert.equal(SettingsModel.stepped({ ...pct, value: 1 }, -1), 0);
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

	// snapScale recovers exact N/120 steps from Hyprland's 2-decimal rounded IPC scale.
	assert.equal(SettingsModel.snapScale(1.33), 160 / 120);
	assert.equal(SettingsModel.snapScale(0.83), 100 / 120);
	same(SettingsModel.logicalSize({ width: 1920, height: 1080, scale: 1.33, transform: 0 }), { w: 1440, h: 810 });

	// reflowLayout keeps 3 monitors flush with zero overlap/gap across fractional scale changes.
	const mons = [
		{ name: "DP-8", description: "DP8", width: 1920, height: 1080, refreshRate: 60, x: 0, y: 0, scale: 0.9, transform: 0 },
		{ name: "DP-7", description: "DP7", width: 1920, height: 1080, refreshRate: 60, x: 2133, y: 0, scale: 0.9, transform: 0 },
		{ name: "eDP-1", description: "EDP", width: 1920, height: 1080, refreshRate: 165, x: 213, y: 1200, scale: 1, transform: 0 },
	];
	for (const nextScale of [1, 0.75, 160 / 120, 100 / 120, 0.85]) {
		const places = SettingsModel.reflowLayout(mons, "desc:DP8", { scale: nextScale });
		const rects = mons.map(m => {
			const out = SettingsModel.displayOutput(m);
			const [px, py] = places[out].split("x").map(Number);
			const sz = SettingsModel.logicalSize(m, out === "desc:DP8" ? { scale: nextScale } : null);
			return { output: out, x: px, y: py, w: sz.w, h: sz.h };
		});
		assert.equal(SettingsModel.layoutValid(rects), true, `layout invalid after scale ${nextScale}`);
	}

	const updated = SettingsModel.applyPlaces({ "desc:DP8": { scale: 0.9, position: "0x0" } }, { "desc:DP8": "0x0", "desc:DP7": "1920x0" });
	assert.equal(updated["desc:DP8"].position, undefined);
	same(updated["layout:desc:DP7|desc:DP8"], { "desc:DP7": "1920x0", "desc:DP8": "0x0" });

	// Moving a bridge monitor freely snaps around peers, re-attaches detached peers on commit, and normalizes to (0, 0).
	const tri = [
		{ output: "desc:DP8", x: 0, y: 0, w: 2133, h: 1200 },
		{ output: "desc:DP7", x: 2133, y: 0, w: 2133, h: 1200 },
		{ output: "desc:EDP", x: 213, y: 1200, w: 1920, h: 1080 },
	];
	const dragged = SettingsModel.snapped(tri, 0, 4260, 12, 30);
	same(dragged, { x: 4266, y: 0 });
	const committed = SettingsModel.commitMove(tri, 0, dragged.x, dragged.y);
	assert.equal(SettingsModel.layoutValid(committed), true);
	assert.equal(Math.min(...committed.map(d => d.x)), 0);
	assert.equal(Math.min(...committed.map(d => d.y)), 0);
	// Fuzz random drop positions across all 3 monitors: every committed layout stays valid and normalized.
	let state = tri;
	for (const [idx, tx, ty] of [
		[1, 100, 100], [2, 1500, -500], [0, -3000, 2000], [1, 2100, 1180], [2, 5000, 5000], [0, 500, 500],
	]) {
		const snapPos = SettingsModel.snapped(state, idx, tx, ty, 30);
		state = SettingsModel.commitMove(state, idx, snapPos.x, snapPos.y);
		assert.equal(SettingsModel.layoutValid(state), true, `invalid after dragging ${idx} to ${tx},${ty}`);
		assert.equal(Math.min(...state.map(d => d.x)), 0);
		assert.equal(Math.min(...state.map(d => d.y)), 0);
	}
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

test("AudioModel.isTrackablePlaybackStream uses only immutable registry fields (never reads bound properties)", () => {
	const guarded = { id: 109, name: "terminal-bell", audio: {}, isStream: true, isSink: true };
	Object.defineProperty(guarded, "properties", {
		get() {
			throw new Error("isTrackablePlaybackStream must not read bound node.properties");
		},
	});
	assert.equal(AudioModel.isTrackablePlaybackStream(guarded), true);
	assert.equal(AudioModel.isTrackablePlaybackStream(null), false);
	assert.equal(AudioModel.isTrackablePlaybackStream({ id: 1, name: "sink", audio: {}, isStream: false, isSink: true }), false);
	assert.equal(AudioModel.isTrackablePlaybackStream({ id: 2, name: "mic", audio: {}, isStream: true, isSink: false }), false);
	assert.equal(AudioModel.isTrackablePlaybackStream(mkStream(7, "pw-play", {})), false);
	assert.equal(AudioModel.isTrackablePlaybackStream(mkStream(8, "quickshell-peak", {})), false);
	assert.equal(AudioModel.isTrackablePlaybackStream(mkStream(9, "obs-loopback", {})), false);
	// A bell/notification stream whose node.name is generic remains trackable even after bound
	// properties classify it as hard-ignored, avoiding bind/unbind oscillation.
	const bellBound = mkStream(109, "terminal", { "media.role": "event", "media.name": "Bell" });
	assert.equal(AudioModel.isTrackablePlaybackStream(bellBound), true);
	assert.equal(AudioModel.isHardIgnored(bellBound), true);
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

	// Unready nodes and unlabeled Electron/app notification chimes are never admitted without qualification.
	assert.equal(AudioModel.isQualifiedStream(unready, false, emptyMic, {}), false);
	assert.equal(AudioModel.isQualifiedStream(appChime, false, emptyMic, {}), false);

	// Explicit media roles and active MPRIS players qualify immediately even when paused/corked.
	assert.equal(AudioModel.isQualifiedStream(player, false, emptyMic, {}), true);
	assert.equal(AudioModel.isQualifiedStream(browser, true, emptyMic, {}), true);
	assert.equal(AudioModel.isQualifiedStream(browser, false, emptyMic, {}), false);

	// Apps actively capturing the microphone (voice calls) qualify immediately by PID or binary.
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

	// Unlabeled non-MPRIS streams (e.g. games/mpv) enter once they prove sustained audible output.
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

const mkPlayer = (dbusName, identity, desktopEntry, isPlaying, canPause = true) => ({
	dbusName,
	identity,
	desktopEntry,
	isPlaying,
	canPause,
});

test("AudioModel singleton playback seeds startup without pausing and pauses previous MPRIS player when newcomer starts", () => {
	const spotify = (playing) => mkPlayer("org.mpris.MediaPlayer2.spotify", "Spotify", "spotify", playing);
	const browser = (playing) => mkPlayer("org.mpris.MediaPlayer2.chromium.instance1234", "Ardia", "ardia", playing);
	const vlc = (playing) => mkPlayer("org.mpris.MediaPlayer2.vlc", "VLC media player", "vlc", playing);

	// Startup seed: already-playing players (even multiple) are recorded without pausing.
	let st = AudioModel.createSingletonState();
	let r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), browser(true)], [], 1000, true);
	same(r.toPause, []);
	st = r.nextState;

	// Once startup settle finishes, still no pause if nothing new started.
	r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), browser(true)], [], 2000, false);
	same(r.toPause, []);
	st = r.nextState;

	// Browser stops; Spotify keeps playing.
	r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), browser(false)], [], 2500, false);
	same(r.toPause, []);
	st = r.nextState;

	// Video starts in browser while Spotify plays -> pause Spotify, keep browser playing.
	r = AudioModel.reconcileSingletonPlayback(st, [browser(true), spotify(true)], [], 3000, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.spotify"]);
	st = r.nextState;

	// Reverse direction: after Spotify settles and user resumes it, browser pauses.
	r = AudioModel.reconcileSingletonPlayback(st, [browser(true), spotify(false)], [], 3300, false);
	same(r.toPause, []);
	st = r.nextState;

	r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), browser(true)], [], 5000, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.chromium.instance1234"]);
	st = r.nextState;

	// Unpausable player is skipped cleanly when a third player starts.
	const unpausable = mkPlayer("org.mpris.MediaPlayer2.radio", "Radio", "radio", true, false);
	st = AudioModel.reconcileSingletonPlayback(AudioModel.createSingletonState(), [unpausable], [], 6000, false).nextState;
	r = AudioModel.reconcileSingletonPlayback(st, [vlc(true), unpausable], [], 7000, false);
	same(r.toPause, []);
});

test("AudioModel singleton playback avoids duplicate pauses on slow players and handles rapid toggling", () => {
	const spotify = (playing) => mkPlayer("org.mpris.MediaPlayer2.spotify", "Spotify", "spotify", playing);
	const firefox = (playing) => mkPlayer("org.mpris.MediaPlayer2.firefox.instance42", "Mozilla Firefox", "firefox", playing);
	const vlc = (playing) => mkPlayer("org.mpris.MediaPlayer2.vlc", "VLC media player", "vlc", playing);

	let st = AudioModel.createSingletonState();
	st = AudioModel.reconcileSingletonPlayback(st, [spotify(true)], [], 1000, false).nextState;

	// Firefox starts -> pauses Spotify.
	let r = AudioModel.reconcileSingletonPlayback(st, [firefox(true), spotify(true)], [], 2000, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.spotify"]);
	st = r.nextState;

	// Rapid state burst before Spotify reports isPlaying=false -> no duplicate pause, Firefox untouched.
	r = AudioModel.reconcileSingletonPlayback(st, [firefox(true), spotify(true)], [], 2100, false);
	same(r.toPause, []);
	st = r.nextState;

	// Once Spotify stops, rapid A -> B -> A toggling within < 1000ms clears cooldown on stop and
	// pauses the other player instead of leaving both playing.
	r = AudioModel.reconcileSingletonPlayback(st, [firefox(true), spotify(false)], [], 2200, false);
	same(r.toPause, []);
	st = r.nextState;
	r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), firefox(true)], [], 2400, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.firefox.instance42"]);
	st = r.nextState;

	r = AudioModel.reconcileSingletonPlayback(st, [spotify(true), firefox(false)], [], 2500, false);
	same(r.toPause, []);
	st = r.nextState;
	r = AudioModel.reconcileSingletonPlayback(st, [firefox(true), spotify(true)], [], 2700, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.spotify"]);
	st = r.nextState;

	// Third player starting while Spotify is still pausing only pauses Firefox (no duplicate pause to Spotify).
	r = AudioModel.reconcileSingletonPlayback(st, [vlc(true), firefox(true), spotify(true)], [], 2800, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.firefox.instance42"]);
});

test("AudioModel singleton playback pauses MPRIS for non-MPRIS qualified streams without self-pausing or pausing on notifications", () => {
	const spotify = mkPlayer("org.mpris.MediaPlayer2.spotify", "Spotify", "spotify", true);
	const browser = mkPlayer("org.mpris.MediaPlayer2.chromium.instance777", "Ardia", "ardia", false);
	const speech = mkPlayer("org.mpris.MediaPlayer2.speech-dispatcher", "speech-dispatcher", "speech-dispatcher", true);
	const playerctld = mkPlayer("org.mpris.MediaPlayer2.playerctld", "playerctld", "playerctld", true);

	assert.equal(AudioModel.isIgnoredMprisPlayer(speech), true);
	assert.equal(AudioModel.isIgnoredMprisPlayer(playerctld), true);
	assert.equal(AudioModel.isIgnoredMprisPlayer(spotify), false);

	const spotifyStream = mkStream(10, "spotify", { "application.name": "Spotify", "application.process.binary": "spotify", "media.role": "Music" });
	const browserStream = mkStream(11, "Ardia", { "application.name": "Ardia", "application.process.binary": "ardia", "application.process.id": "777" });
	const notifyStream = mkStream(12, "bell", { "application.name": "Notify", "media.role": "notification" });
	const chimeStream = mkStream(13, "pw-play", { "application.name": "pw-play" });
	const mpvStream = mkStream(14, "mpv", { "application.name": "mpv", "application.process.binary": "mpv", "media.role": "video" });

	assert.equal(AudioModel.findMprisForStream(spotifyStream, [spotify, browser]), spotify);
	assert.equal(AudioModel.findMprisForStream(browserStream, [spotify, browser]), browser);
	assert.equal(AudioModel.findMprisForStream(mpvStream, [spotify, browser]), null);

	// Seed with Spotify playing (and ignored system MPRIS entries present).
	let st = AudioModel.reconcileSingletonPlayback(AudioModel.createSingletonState(), [spotify, browser, speech, playerctld], [], 1000, false).nextState;

	// Spotify's own PipeWire stream, a paused browser's lingering stream, and notification/system chimes
	// must NOT pause Spotify.
	let r = AudioModel.reconcileSingletonPlayback(
		st,
		[spotify, browser, speech, playerctld],
		[spotifyStream, browserStream, notifyStream, chimeStream],
		2000,
		false
	);
	same(r.toPause, []);
	st = r.nextState;

	// A qualified non-MPRIS video/game stream (mpv without MPRIS) starts -> pauses Spotify.
	r = AudioModel.reconcileSingletonPlayback(st, [spotify, browser], [spotifyStream, mpvStream], 3000, false);
	same(r.toPause.map((p) => p.dbusName), ["org.mpris.MediaPlayer2.spotify"]);
	st = r.nextState;

	// Steady-state re-evaluation while mpv keeps playing does not re-trigger pause.
	r = AudioModel.reconcileSingletonPlayback(st, [spotify, browser], [mpvStream], 4500, false);
	same(r.toPause, []);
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

// --- BatteryModel.js ---------------------------------------------------------
const BatteryModel = loadQmlJs("BatteryModel.js");

test("BatteryModel parses power probe output and keeps charger-online state authoritative", () => {
	same(BatteryModel.parseProbe("1\nCharging\n"), { chargerOnline: true, kernelStatus: "Charging" });
	same(BatteryModel.parseProbe("1\nNot charging\n"), { chargerOnline: true, kernelStatus: "Not charging" });
	same(BatteryModel.parseProbe("0\nDischarging\n"), { chargerOnline: false, kernelStatus: "Discharging" });
	same(BatteryModel.parseProbe(""), { chargerOnline: false, kernelStatus: "" });

	// Charger online overrides lagging or flickering Discharging/Unknown/empty kernel status,
	// while preserving Full and battery-care's Not charging.
	assert.equal(BatteryModel.deriveStatus("Discharging", true, false), "Charging");
	assert.equal(BatteryModel.deriveStatus("Unknown", true, false), "Charging");
	assert.equal(BatteryModel.deriveStatus("", true, false), "Charging");
	assert.equal(BatteryModel.deriveStatus("Charging", true, false), "Charging");
	assert.equal(BatteryModel.deriveStatus("Full", true, false), "Full");
	assert.equal(BatteryModel.deriveStatus("Not charging", true, false), "Not charging");

	// Unplug settling immediately reports Discharging while kernel status catches up.
	assert.equal(BatteryModel.deriveStatus("Charging", false, true), "Discharging");
	assert.equal(BatteryModel.deriveStatus("Not charging", false, true), "Discharging");
	assert.equal(BatteryModel.deriveStatus("Charging", false, false), "Charging");
	assert.equal(BatteryModel.deriveStatus("Discharging", false, false), "Discharging");
	assert.equal(BatteryModel.deriveStatus("", false, false), "");
});

test("BatteryModel tracks unplug settling and suppresses low-battery alerts while charging", () => {
	// Unplug from AC while kernel still reports Charging starts the settle window.
	same(BatteryModel.stepUnplugSettle(true, false, "Charging", false), { settling: true, timer: "restart" });
	// Intermediate Unknown/Not charging blips keep settling until Discharging arrives.
	same(BatteryModel.stepUnplugSettle(false, false, "Unknown", true), { settling: true, timer: "keep" });
	same(BatteryModel.stepUnplugSettle(false, false, "Discharging", true), { settling: false, timer: "stop" });
	// Re-plugging cancels settling immediately.
	same(BatteryModel.stepUnplugSettle(false, true, "Discharging", true), { settling: false, timer: "stop" });

	// Never warns when charger is online, not on battery, or battery is absent.
	assert.equal(BatteryModel.pendingLowLevel(true, false, true, 4, 101), 0);
	assert.equal(BatteryModel.pendingLowLevel(true, true, true, 4, 101), 0);
	assert.equal(BatteryModel.pendingLowLevel(false, true, false, 4, 101), 0);

	// Warns once at 10% and once at 5% when genuinely discharging without a charger.
	assert.equal(BatteryModel.pendingLowLevel(true, true, false, 10, 101), 10);
	assert.equal(BatteryModel.pendingLowLevel(true, true, false, 8, 10), 0);
	assert.equal(BatteryModel.pendingLowLevel(true, true, false, 5, 10), 5);
	assert.equal(BatteryModel.pendingLowLevel(true, true, false, 3, 5), 0);

	// Re-arms thresholds only after charging actually climbs above them.
	assert.equal(BatteryModel.rearmWarnedAt(4, 5), 5);
	assert.equal(BatteryModel.rearmWarnedAt(6, 5), 10);
	assert.equal(BatteryModel.rearmWarnedAt(10, 10), 10);
	assert.equal(BatteryModel.rearmWarnedAt(11, 10), 101);
	assert.equal(BatteryModel.rearmWarnedAt(11, 5), 101);
});

test("SettingsModel manages quick app key choices and optimistic rebind/removal", () => {
	same(SettingsModel.quickAppKeys("c", ["A", "D", "T"]), ["A", "C", "D", "T"]);
	same(SettingsModel.quickAppKeys("C", ["A", "C", "T"]), ["A", "C", "T"]);

	const data = {
		freeKeys: ["A", "D", "T"],
		specials: [
			{ name: "calendar", key: "C", app: "Google Calendar" },
			{ name: "mail", key: "E", app: "Gmail" },
		],
	};
	const rebound = SettingsModel.quickAppWithKey(data, "calendar", "t");
	same(rebound.specials.find((s) => s.name === "calendar").key, "T");
	same(rebound.freeKeys, ["A", "C", "D"]);
	// Original object is not mutated.
	same(data.specials[0].key, "C");

	const removed = SettingsModel.quickAppWithout(rebound, "mail");
	same(removed.specials.map((s) => s.name), ["calendar"]);
	same(removed.freeKeys, ["A", "C", "D", "E"]);
});

console.log(`unit_js: ${passed} tests passed`);
