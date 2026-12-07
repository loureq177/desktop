pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import "LuaStore.js" as LuaStore

// What the settings list can change: displays (displays.lua), look (apply-ui),
// shell prefs (Prefs), hypridle timeouts (idle.conf), and Hyprland options (settings.lua);
// kind is bool, int, float, enum, text or color.
Singleton {
	id: root

	property var hyprOptions: []
	property var uiValues: []
	property var uiChoices: ({})
	// Hyprland's options changed here, by name, each with its value as Lua (including hand-edited lines).
	property var saved: ({})
	property string lastError: ""
	readonly property bool loaded: hyprOptions.length > 0

	readonly property string configDir: Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"
	readonly property string savedPath: configDir + "/hypr/settings.lua"

	readonly property var monitors: Hyprland.monitors.values.map(m => m.lastIpcObject).filter(m => m.name && m.name !== "FALLBACK")
	property var savedDisplays: ({})

	// Left out: ui.toml-managed look.lua options, Xwayland (xwayland-satellite),
	// workspaces.lua-managed swipe flag, debug:*, and per-monitor VRR in Displays.
	readonly property var notHere: [
		"general:gaps_in", "general:gaps_out", "general:border_size",
		"general:col.active_border", "general:col.inactive_border",
		"decoration:rounding", "decoration:rounding_power",
		"decoration:active_opacity", "decoration:inactive_opacity", "decoration:dim_special",
		"decoration:shadow:color", "xwayland:enabled", "gestures:workspace_swipe_use_r", "misc:vrr"
	]

	readonly property var pages: [
		{ key: "displays", label: "Displays", icon: "monitor", keywords: "monitors screens arrangement", desc: "Resolution, refresh rate, scale, rotation and brightness" },
		{ key: "appearance", label: "Appearance", icon: "droplet", keywords: "theme look colors wallpaper", desc: "Wallpaper, accents, window borders, gaps, blur and fonts", subs: ["Wallpaper", "Colors", "Windows", "Effects", "Text", "Pointer", "Apps"] },
		{ key: "desktop", label: "Desktop", icon: "layout-grid", keywords: "bar clock", desc: "Top bar, clock, weather, night light and hidden apps", subs: ["Top bar", "Clock", "Weather", "Night light", "Launcher"] },
		{ key: "windows", label: "Windows", icon: "app-window", desc: "Tiling layout, focus behavior and resizing" },
		{ key: "keyboard", label: "Keyboard", icon: "keyboard", desc: "Shortcuts, keyboard layout and key repeat", subs: ["", "Typing"] },
		{ key: "mouse", label: "Mouse & touchpad", icon: "mouse", desc: "Pointer speed, acceleration, scrolling and touchpad", subs: ["Mouse", "Touchpad", "Pointer"] },
		{ key: "idle", label: "Idle & sleep", icon: "hourglass", keywords: "battery power suspend lock", desc: "Lock, screen off, sleep timeouts and battery care", subs: ["Timeouts", "Battery"] },
		{ key: "advanced", label: "Advanced", icon: "code", keywords: "hyprland options", desc: "Theme colors, lock screen and every Hyprland option" }
	]

	function page(key: string): var {
		return pages.find(p => p.key === key);
	}

	function pageEntries(key: string): var {
		var subs = page(key)?.subs ?? [];
		var rank = e => {
			var i = subs.indexOf(e.sub);
			return i === -1 ? subs.length : i;
		};
		return entries.filter(e => e.section === key).map((e, i) => ({ e: e, i: i }))
			.sort((a, b) => rank(a.e) - rank(b.e) || a.i - b.i).map(x => x.e);
	}

	readonly property var curated: ({
		"general:layout": { section: "windows", label: "Layout", icon: "layout-grid", desc: "How new windows share the screen",
			choices: [["dwindle", "Split in halves"], ["master", "One large, the rest stacked"], ["scrolling", "Side by side, scrolling"], ["monocle", "One at a time"]] },
		"input:follow_mouse": { section: "windows", label: "Keyboard focus", icon: "mouse-pointer-2", desc: "Which window takes the keyboard",
			choices: [[1, "Follows the pointer"], [0, "On a click"]] },
		"general:resize_on_border": { section: "windows", label: "Resize from the edges", icon: "maximize-2", desc: "Drag a window's border, or the gap beside it" },
		"misc:focus_on_activate": { section: "windows", label: "Bring forward what asks for it", icon: "app-window", desc: "An app that asks to be seen (a link opened in the browser) comes to the front" },
		"decoration:dim_inactive": { section: "appearance", sub: "Windows", label: "Dim inactive windows", icon: "contrast", desc: "All but the focused window a little darker" },
		"decoration:dim_strength": { section: "appearance", sub: "Windows", label: "How much they dim", icon: "contrast", unit: "%", desc: "Focus dims them more, even with dimming off" },
		"decoration:shadow:enabled": { section: "appearance", sub: "Effects", label: "Window shadows", icon: "square" },
		"decoration:blur:enabled": { section: "appearance", sub: "Effects", label: "Blur", icon: "sparkles", desc: "Frosted glass behind the panels and see-through windows" },
		"animations:enabled": { section: "appearance", sub: "Effects", label: "Animations", icon: "activity", desc: "Windows and workspaces move instead of jumping" },
		"input:kb_layout": { section: "keyboard", label: "Layout", icon: "languages", desc: "What the keys type" },
		"input:kb_variant": { section: "keyboard", label: "Layout variant", icon: "languages", desc: "A variant of the layout as XKB names it (intl, dvorak); empty for none" },
		"input:repeat_delay": { section: "keyboard", sub: "Typing", label: "Repeat after", icon: "clock", unit: "ms", min: 100, max: 1000, step: 25, desc: "How long a key is held before it repeats" },
		"input:repeat_rate": { section: "keyboard", sub: "Typing", label: "Repeat speed", icon: "repeat", unit: "/s", min: 1, max: 100, step: 5, desc: "Repeats a second while a key is held" },
		"input:numlock_by_default": { section: "keyboard", sub: "Typing", label: "Num Lock on at start", icon: "keyboard" },
		"input:sensitivity": { section: "mouse", sub: "Mouse", label: "Pointer speed", icon: "gauge", desc: "Slower below 0, faster above; the touchpad's too" },
		"input:accel_profile": { section: "mouse", sub: "Mouse", label: "Acceleration", icon: "mouse-pointer-2",
			choices: [["", "Default"], ["adaptive", "Faster as it moves faster"], ["flat", "The same at any speed"]] },
		"input:natural_scroll": { section: "mouse", sub: "Mouse", label: "Natural scrolling", icon: "arrow-down-up", desc: "The page moves with the wheel, as on a phone" },
		"input:scroll_factor": { section: "mouse", sub: "Mouse", label: "Scroll speed", icon: "mouse", unit: "×", min: 0.2, max: 5, step: 0.1 },
		"input:left_handed": { section: "mouse", sub: "Mouse", label: "Left-handed", icon: "mouse", desc: "The buttons swapped" },
		"input:touchpad:natural_scroll": { section: "mouse", sub: "Touchpad", label: "Natural scrolling", icon: "arrow-down-up", desc: "The page moves with the fingers, as on a phone" },
		"input:touchpad:tap-to-click": { section: "mouse", sub: "Touchpad", label: "Tap to click", icon: "hand", desc: "One finger clicks, two right-click, three middle-click" },
		"input:touchpad:tap-and-drag": { section: "mouse", sub: "Touchpad", label: "Tap and drag", icon: "hand", desc: "A tap, then hold and move, drags" },
		"input:touchpad:disable_while_typing": { section: "mouse", sub: "Touchpad", label: "Off while typing", icon: "keyboard" },
		"input:touchpad:clickfinger_behavior": { section: "mouse", sub: "Touchpad", label: "Two fingers to right-click", icon: "hand", desc: "A press with two fingers right-clicks, with three middle-clicks, instead of the pad's corners" },
		"input:touchpad:scroll_factor": { section: "mouse", sub: "Touchpad", label: "Scroll speed", icon: "gauge", unit: "×", min: 0.2, max: 5, step: 0.1 },
		"cursor:hide_on_key_press": { section: "mouse", sub: "Pointer", label: "Hide while typing", icon: "mouse-pointer-2", desc: "Back as the mouse moves" },
		"cursor:inactive_timeout": { section: "mouse", sub: "Pointer", label: "Hide when still", icon: "clock", unit: "s", min: 0, max: 60, step: 1, desc: "Time without a move before it hides; 0 never" }
	})

	readonly property var hyprIcons: ({
		general: "layout-grid", decoration: "sparkles", animations: "activity", input: "keyboard",
		gestures: "hand", group: "layout-grid", misc: "code", binds: "keyboard", cursor: "mouse",
		render: "eye", dwindle: "layout-grid", master: "layout-grid", scrolling: "layout-grid"
	})

	readonly property var uiMeta: ({
		"colors.accent_blue": { section: "appearance", sub: "Colors", label: "Accent", icon: "palette", desc: "What is on or picked, and one end of the windows' border", presets: true },
		"colors.accent_purple": { section: "appearance", sub: "Colors", label: "Second accent", icon: "palette", desc: "The other end of the windows' border", presets: true },
		"rounding.window": { section: "appearance", sub: "Windows", label: "Corner rounding", icon: "rounded-corner", min: 0, max: 24, unit: "px", desc: "How round the corners of windows and panels are" },
		"border.size": { section: "appearance", sub: "Windows", label: "Border width", icon: "square", min: 0, max: 8, unit: "px", desc: "The colored edge of the focused window" },
		"spacing.gaps_in": { section: "appearance", sub: "Windows", label: "Gaps between windows", icon: "move", min: 0, max: 40, unit: "px" },
		"spacing.gaps_out": { section: "appearance", sub: "Windows", label: "Gaps at the screen's edges", icon: "move", min: 0, max: 60, unit: "px" },
		"spacing.fill_single": { section: "appearance", sub: "Windows", label: "A lone window fills the screen", icon: "panel-top", desc: "Up to the bar, with no gaps, while it is the only one on its workspace" },
		"opacity.inactive": { section: "appearance", sub: "Windows", label: "Inactive window opacity", icon: "contrast", min: 0.5, max: 1, step: 0.05, unit: "%" },
		"opacity.dim_special": { section: "appearance", sub: "Windows", label: "Dim behind special workspaces", icon: "contrast", min: 0, max: 1, step: 0.05, unit: "%", desc: "How dark the desktop gets behind an app's special workspace and the panels" },
		"font.family": { section: "appearance", sub: "Text", label: "Shell font", icon: "type", desc: "The bar, the panels and the lock screen" },
		"font.mono": { section: "appearance", sub: "Text", label: "Monospace font", icon: "type", desc: "Terminals and numbers on the bar" },
		"font.ui": { section: "appearance", sub: "Text", label: "App font", icon: "type", desc: "GTK and Qt apps: the family and its size, as \"Adwaita Sans 12\"" },
		"theme.name": { section: "appearance", sub: "Colors", label: "Theme", icon: "palette", keywords: "colors palette appearance style", desc: "The desktop's colours, apps, terminal and Neovim too" },
		"theme.cursor": { section: "appearance", sub: "Pointer", label: "Cursor theme", icon: "mouse-pointer-2" },
		"font.size_cursor": { section: "appearance", sub: "Pointer", label: "Cursor size", icon: "mouse-pointer-2", sizes: [16, 20, 24, 32, 40, 48, 64] },
		"theme.icon": { section: "appearance", sub: "Apps", label: "Icon theme", icon: "palette" },
		"theme.gtk": { section: "appearance", sub: "Apps", label: "App theme", icon: "app-window", desc: "How GTK apps look" },
		"rounding.power": { sub: "Windows", label: "Corner shape", min: 1, max: 10, step: 0.5, desc: "2 is a circle's arc, higher is squarer, as on a phone" },
		"opacity.active": { sub: "Windows", label: "Active window opacity", min: 0.5, max: 1, step: 0.05, unit: "%" },
		"lock.brightness": { sub: "Lock screen", label: "Background brightness", min: 0, max: 1, step: 0.05, unit: "%", desc: "The blurred wallpaper behind the clock" },
		"lock.vibrancy": { sub: "Lock screen", label: "Background vibrancy", min: 0, max: 1, step: 0.05, unit: "%" },
		"colors.bg_main": { sub: "Theme colors", label: "Background" },
		"colors.bg_card": { sub: "Theme colors", label: "Panels" },
		"colors.bg_hover": { sub: "Theme colors", label: "Hover" },
		"colors.border": { sub: "Theme colors", label: "Borders" },
		"colors.accent_green": { sub: "Theme colors", label: "Success", desc: "A running app, a result" },
		"colors.warning": { sub: "Theme colors", label: "Warning", desc: "Focus, the night light, low battery" },
		"colors.critical": { sub: "Theme colors", label: "Error" },
		"colors.text_main": { sub: "Theme colors", label: "Text" },
		"colors.text_dim": { sub: "Theme colors", label: "Secondary text" },
		"colors.text_muted": { sub: "Theme colors", label: "Muted text" },
		"colors.shadow": { sub: "Theme colors", label: "Shadow" },
		"colors.bg_deep": { sub: "Theme colors", label: "Focus background", desc: "The plain wallpaper of Focus" },
		"colors.teal": { sub: "Theme colors", label: "Teal", desc: "The terminal's cyan" },
		"colors.pink": { sub: "Theme colors", label: "Pink" },
		"colors.orange": { sub: "Theme colors", label: "Orange" }
	})

	readonly property var accentPresets: uiChoices.accents ?? []

	function refresh(): void {
		if (!describe.running)
			describe.running = true;
		Hyprland.refreshMonitors();
		if (!uiDump.running)
			uiDump.running = true;
		Theme.refreshWallpapers();
		if (!bedtimeGet.running)
			bedtimeGet.running = true;
	}

	Component.onCompleted: refresh()

	function humanize(text: string): string {
		var t = text.replace(/^col\./, "color ").replace(/^kb_/, "keyboard ").replace(/[._]/g, " ")
			.replace(/\b(vrr|vfr|dpms|hdr)\b/g, w => w.toUpperCase());
		return t.charAt(0).toUpperCase() + t.slice(1);
	}

	function groupOf(section: string, sub: string): string {
		return page(section).label + (sub !== "" ? " › " + sub : "");
	}

	function wallpaperThumb(stem: string): string {
		if (!stem)
			return "";
		var found = Theme.wallpapers.find(p => p.replace(/^.*\//, "").replace(/\.[^.]*$/, "") === stem);
		return found ? Theme.wallpaperThumbUrl(found) : "";
	}

	readonly property var uiEntries: uiValues.map(v => {
		var name = v.section + "." + v.key;
		var meta = uiMeta[name] ?? { sub: humanize(v.section), label: humanize(v.key) };
		var section = meta.section ?? "advanced";
		var choices = uiChoices[name] ? uiChoices[name].map(c => {
				if (typeof c !== "object")
					return { label: c, value: c };
				if (name === "theme.name")
					return { label: c.label, value: c.value, thumb: root.wallpaperThumb(c.wallpaper ?? ""), palette: c.palette };
				return c;
			})
			: meta.sizes ? meta.sizes.concat(meta.sizes.includes(v.value) ? [] : [v.value]).sort((a, b) => a - b).map(n => ({ label: n + " px", value: n }))
			: meta.presets ? accentPresets.concat(accentPresets.some(p => p[0] === v.value) ? [] : [[v.value, "Custom"]]).map(p => ({ label: p[1], value: p[0], swatch: p[0] }))
			: null;
		return {
			id: "ui:" + name, source: "ui", name: name, section: section, sub: meta.sub,
			group: groupOf(section, meta.sub), label: meta.label, unit: meta.unit, desc: meta.desc ?? "",
			keywords: meta.keywords ?? "",
			kind: choices ? "enum" : v.kind === "str" ? "text" : v.kind,
			stepless: choices !== null && !meta.sizes,
			value: v.value, before: v.before,
			min: meta.min ?? null, max: meta.max ?? null, step: meta.step ?? 1, choices: choices,
			custom: meta.presets ? t => /^#?[0-9a-f]{6}$/i.test(t.trim()) ? "#" + t.trim().replace("#", "").toLowerCase() : undefined : null,
			customLabel: val => "Custom " + val,
			customHint: meta.presets ? "or type one: #f0883e" : "",
			presets: !!meta.presets,
			icon: meta.icon ?? (meta.sub === "Theme colors" ? "droplet" : meta.sub === "Lock screen" ? "lock" : "app-window"),
			isChanged: () => v.before !== undefined && v.before !== null,
			reset: () => uiApply.run(["--reset=" + name], name),
			apply: val => {
				root.uiValues = root.uiValues.map(x => x.section + "." + x.key === name ? Object.assign({}, x, { value: val, before: x.before ?? v.value }) : x);
				uiApply.run(["--set=" + name + "=" + String(val)], name);
			}
		};
	})

	readonly property var hyprEntries: hyprOptions.filter(o => !notHere.includes(o.name) && !o.name.startsWith("debug:") && !Array.isArray(o.default)).map((o, order) => {
		var parts = o.name.split(":");
		var last = parts.pop();
		var cur = curated[o.name];
		var section = cur?.section ?? "advanced";
		var sub = cur ? (cur.sub ?? "") : parts.map(humanize).join(" › ");
		var number = typeof o.default === "number";
		var current = o.current === "[[EMPTY]]" ? "" : o.current;
		var choices = cur?.choices ? cur.choices.concat(cur.choices.some(c => c[0] === current) ? [] : [[current, String(current)]]).map(c => ({ label: c[1], value: c[0] }))
			: number && Array.isArray(o.map) && o.map.length > 0
			? o.map.map(m => ({ label: Object.keys(m)[0], value: m[Object.keys(m)[0]] })).sort((a, b) => a.value - b.value)
			: null;
		var float = number && ([o.default, o.current, o.min, o.max].some(n => typeof n === "number" && !Number.isInteger(n))
			|| (typeof o.min === "number" && typeof o.max === "number" && o.max - o.min <= 1));
		if (o.name === "input:kb_layout" && root.layouts.length > 0)
			choices = (root.layouts.some(l => l.value === o.current) ? [] : [{ label: String(o.current), value: o.current }]).concat(root.layouts);
		var kind = typeof o.default === "boolean" ? "bool"
			: choices ? "enum"
			: number ? (float ? "float" : "int")
			: /^col\.|color/.test(last) ? "color" : "text";
		return {
			id: "hyprland:" + o.name, source: "hyprland", name: o.name, section: section, sub: sub,
			group: groupOf(section, sub), order: cur ? Object.keys(curated).indexOf(o.name) : 1000 + order,
			stepless: o.name === "input:kb_layout", label: cur?.label ?? humanize(last), unit: cur?.unit,
			desc: cur?.desc ?? (o.description ? o.description.charAt(0).toUpperCase() + o.description.slice(1) : ""),
			kind: kind, value: current, defaultValue: o.default,
			min: cur?.min !== undefined ? cur.min : (typeof o.min === "number" ? o.min : null),
			max: cur?.max !== undefined ? cur.max : (typeof o.max === "number" ? o.max : null),
			step: cur?.step !== undefined ? cur.step : (float ? (o.max - o.min > 10 ? 0.5 : 0.05) : 1),
			choices: choices, icon: cur?.icon ?? hyprIcons[parts[0]] ?? "code",
			isChanged: () => root.saved[o.name] !== undefined,
			reset: () => root.resetHyprOption(o.name),
			apply: val => root.setHyprOption(o.name, kind === "color" ? hyprColorInput(String(val)) : val)
		};
	}).sort((a, b) => a.order - b.order)

	function displayOutput(m: var): string {
		return m.description ? "desc:" + m.description : m.name;
	}

	// Scales Hyprland takes without a warning: whole logical pixels, in 1/120 steps.
	function scales(m: var): var {
		var out = [];
		for (var lw = Math.ceil(m.width / 3); lw <= m.width; lw++) {
			if ((m.height * lw) % m.width === 0 && (120 * m.width) % lw === 0)
				out.push(m.width / lw);
		}
		return out.reverse();
	}

	function currentMode(m: var): string {
		return m.width + "x" + m.height + "@" + m.refreshRate.toFixed(2);
	}

	function builtIn(m: var): bool {
		return /^(eDP|LVDS|DSI)/.test(m.name);
	}

	function displayName(m: var): string {
		if (builtIn(m))
			return "Built-in display";
		var named = [m.make, m.model].filter(t => t && t !== "Unknown").join(" ").trim();
		return named || m.description || m.name;
	}

	// Separated from displayEntries so brightness key/slider ticks do not recompute scales(m).
	readonly property var brightnessEntry: Brightness.percent < 0 ? [] : [{
		id: "display:brightness", source: "display", keywords: "monitors screens backlight",
		name: "Brightness", section: "displays", sub: "Built-in display", group: "Displays › Built-in display",
		label: "Brightness", desc: "The built-in display's backlight",
		kind: "int", unit: "%", value: Brightness.percent, min: 0, max: 100, step: 5, icon: "sun",
		apply: v => Brightness.setPercent(v)
	}]

	function displayChanged(output: string, fields: var): bool {
		var list = output ? [root.savedDisplays[output] ?? {}] : Object.values(root.savedDisplays);
		return list.some(d => fields.some(f => d[f] !== undefined));
	}

	function resetDisplayFields(output: string, fields: var): void {
		var outputs = output ? [output] : Object.keys(root.savedDisplays).filter(k => fields.some(f => root.savedDisplays[k][f] !== undefined));
		var kept = Object.assign({}, root.savedDisplays);
		for (const o of outputs) {
			var d = Object.assign({}, kept[o]);
			fields.forEach(k => delete d[k]);
			if (Object.keys(d).length === 0)
				delete kept[o];
			else
				kept[o] = d;
		}
		root.savedDisplays = kept;
		root.pendingForget = root.pendingForget.concat(outputs);
		writeDisplays();
	}

	readonly property var displayEntries: {
		var activeMonitors = root.monitors.filter(m => m.x > -10000);
		var hasSavedPos = Object.values(root.savedDisplays).some(d => d.position !== undefined);
		var arrangementEntry = activeMonitors.length > 1 || hasSavedPos ? [{
			id: "display:arrangement", source: "display", name: "Arrangement", section: "displays", sub: "",
			group: "Displays", label: "Arrangement", desc: "Where the screens stand to each other",
			keywords: "monitors screens layout position arrange", kind: "arrange", icon: "layout-grid",
			value: activeMonitors.slice().sort((a, b) => a.x - b.x || a.y - b.y).map(m => displayName(m)).join(" · "),
			isChanged: () => root.displayChanged("", ["position"]),
			reset: () => root.resetDisplayFields("", ["position"])
		}] : [];
		return root.monitors.reduce((list, m) => {
			var output = displayOutput(m);
			var validScales = root.scales(m);
			var snapScale = v => validScales.find(s => Math.abs(s - v) < 0.001) ?? v;
			var modes = (m.availableModes ?? []).map(s => s.replace(/Hz$/, ""));
			if (!modes.includes(currentMode(m)))
				modes.unshift(currentMode(m));
			var sub = displayName(m);
			var saved = root.savedDisplays[output] ?? {};
			var item = (extra, fields) => Object.assign({
				source: "display", keywords: "monitors screens", output: output, section: "displays", sub: sub,
				group: "Displays › " + sub, desc: m.name + (m.description ? " · " + m.description : ""),
				kind: "enum", stepless: true,
				isChanged: () => root.displayChanged(output, fields),
				reset: () => root.resetDisplayFields(output, fields)
			}, extra);
			return list.concat([
				item({
					id: "display:" + m.name + ":mode", name: m.name + " mode", label: "Resolution and refresh",
					value: currentMode(m), icon: "monitor",
					choices: modes.map(s => ({ label: s.replace("x", "×").replace("@", " · ").replace(/\.00$/, "") + " Hz", value: s })),
					apply: v => root.setDisplay(m, { mode: v, scale: snapScale(m.scale) })
				}, ["mode", "scale"]),
				item({
					id: "display:" + m.name + ":scale", name: m.name + " scale", label: "Scale",
					value: m.scale, icon: "sliders-horizontal",
					choices: validScales.map(v => Math.abs(v - m.scale) < 0.001 ? m.scale : v).concat([m.scale]).filter((v, i, all) => all.indexOf(v) === i).sort((a, b) => a - b).map(v => ({ label: Math.round(v * 100) + "%", value: v })),
					customLabel: v => Math.round(v * 100) + "%",
					customHint: "or type one: 130%",
					custom: t => {
						var n = Number(t.replace("%", "").replace(",", ".").trim());
						if (t.trim() === "" || isNaN(n) || n <= 0)
							return undefined;
						n = n >= 10 ? n / 100 : n;
						return validScales.reduce((best, v) => Math.abs(v - n) < Math.abs(best - n) ? v : best, 1);
					},
					apply: v => root.setDisplay(m, { mode: currentMode(m), scale: snapScale(v) })
				}, ["mode", "scale"]),
				item({
					id: "display:" + m.name + ":rotation", name: m.name + " rotation", label: "Rotation",
					keywords: "monitors screens orientation portrait transform", value: m.transform, icon: "rotate-cw",
					choices: (m.transform < 4 ? [] : [{ label: "Flipped", value: m.transform }]).concat([["Normal", 0], ["90°", 1], ["180°", 2], ["270°", 3]].map(([label, v]) => ({ label: label, value: v }))),
					apply: v => root.setDisplay(m, { transform: v })
				}, ["transform"]),
				item({
					id: "display:" + m.name + ":vrr", name: m.name + " variable refresh rate", label: "Variable refresh rate",
					keywords: "monitors screens vrr adaptive sync freesync g-sync",
					value: saved.vrr ?? (m.vrr ? 1 : 0), icon: "activity",
					choices: [{ label: "Off", value: 0 }, { label: "On", value: 1 }, { label: "In fullscreen", value: 2 }],
					apply: v => root.setDisplay(m, { vrr: v })
				}, ["vrr"])
			]);
		}, arrangementEntry);
	}

	readonly property var prefEntries: {
		var entry = (key, sub, label, desc, icon, extra) => Object.assign({
			id: "pref:" + key, source: "pref", key: key, name: label, section: "desktop", sub: sub, group: "Desktop › " + sub,
			label: label, desc: desc, kind: "bool", value: Prefs.values[key], icon: icon,
			apply: v => Prefs.set(key, v), isChanged: () => Prefs.changed(key), reset: () => Prefs.reset(key)
		}, extra ?? {});
		return [
			entry("batteryIcon", "Top bar", "Battery icon", "On the bar; off with percentage shows only the number and a bolt while charging", "battery-medium"),
			entry("batteryPercent", "Top bar", "Battery percentage", "On the bar, not only on hover", "battery-medium"),
			entry("weather", "Top bar", "Weather", "The temperature and the sky, a click for the forecast", "cloud-sun"),
			entry("clockSeconds", "Clock", "Seconds", "In the time on the bar", "clock"),
			entry("clockWeekday", "Clock", "Day of the week", "Before the date: Wed 4 Nov", "calendar", { keywords: "date" }),
			entry("weatherCity", "Weather", "Location", "A town or a city; empty finds it from the network", "map-pin",
				{ kind: "text", emptyLabel: "Automatic", keywords: "city place forecast" })
		];
	}

	function halfHours(from: int, to: int): var {
		var out = [];
		for (var t = from * 2; t <= to * 2; t++)
			out.push(String(Math.floor(t / 2)).padStart(2, "0") + ":" + (t % 2 ? "30" : "00"));
		return out;
	}

	readonly property var desktopEntries: {
		var night = (key, label, icon, times, value, defVal, apply, resetFn) => ({
			id: "nightlight:" + key, source: "nightlight", key: key, name: label, section: "desktop", sub: "Night light",
			group: "Desktop › Night light", label: label, icon: icon, kind: "enum", value: value, keywords: "night light schedule blue light",
			desc: "On its own each day; the switch in Actions overrides it until the next change",
			choices: times.concat(times.includes(value) ? [] : [value]).map(t => ({ label: t, value: t })),
			apply: apply, isChanged: () => value !== defVal, reset: resetFn
		});
		return [
			night("on", "Turns on at", "sunset", halfHours(16, 23), Modes.nightStart, Modes.defaultNightStart,
				v => Modes.setSchedule(v, Modes.dayStart), () => Modes.setSchedule(Modes.defaultNightStart, Modes.dayStart)),
			night("off", "Turns off at", "sunrise", halfHours(4, 10), Modes.dayStart, Modes.defaultDayStart,
				v => Modes.setSchedule(Modes.nightStart, v), () => Modes.setSchedule(Modes.nightStart, Modes.defaultDayStart))
		].concat(bedtimeEntries, [{
			id: "apps:hidden", source: "apps", name: "Hidden apps", section: "desktop", sub: "Launcher", group: "Desktop › Launcher",
			label: "Hidden apps", icon: "eye-off", kind: "enum", stepless: true, value: "", keywords: "launcher hide show apps",
			valueText: Prefs.hiddenApps.length === 0 ? "None" : Prefs.hiddenApps.length + " hidden",
			desc: "Delete twice on an app in the launcher hides it; pick one here to show it again",
			choices: Prefs.hiddenApps.map(a => ({ label: a.name, value: a.id })),
			apply: v => Prefs.unhideApp(v)
		}]);
	}

	// Machine-local `bedtime` helper, when installed: { at: "21:30", def: "21:30" }.
	property var bedtime: null
	readonly property string bedtimeBin: Commands.bin + "bedtime"

	readonly property var bedtimeEntries: {
		if (!bedtime)
			return [];
		var times = halfHours(20, 23);
		return [{
			id: "bedtime", source: "bedtime", name: "Wi-Fi off at", section: "desktop", sub: "Bedtime", group: "Desktop › Bedtime",
			label: "Wi-Fi off at", icon: "moon", kind: "enum", value: bedtime.at, keywords: "bedtime curfew night sleep wifi",
			desc: "Each night until 07:00, with a warning 15 minutes before",
			choices: times.concat(times.includes(bedtime.at) ? [] : [bedtime.at]).map(t => ({ label: t, value: t })),
			apply: v => setBedtime(v), isChanged: () => bedtime.at !== bedtime.def, reset: () => setBedtime(bedtime.def)
		}];
	}

	function setBedtime(at: string): void {
		root.bedtime = Object.assign({}, root.bedtime, { at: at });
		bedtimeSet.run(["set", at]);
	}

	readonly property var wallpaperEntries: Theme.wallpapers.length === 0 ? [] : [{
		id: "wallpaper", source: "wallpaper", name: "Wallpaper", section: "appearance", sub: "Wallpaper", group: "Appearance › Wallpaper",
		label: "Wallpaper", icon: "image", kind: "enum", value: Theme.wallpaperPath, keywords: "background picture",
		desc: "Your own go in ~/Pictures/Wallpapers",
		choices: Theme.wallpapers.map(p => ({ label: p.split("/").pop().replace(/\.[^.]+$/, "").replace(/[-_]/g, " "), value: p, thumb: Theme.wallpaperThumbUrl(p) })),
		apply: v => Theme.setWallpaper(v)
	}]

	property var idleDefaults: ({})
	property var idleSaved: ({})

	function duration(seconds: int): string {
		return seconds % 3600 === 0 ? seconds / 3600 + " h" : Math.round(seconds / 60) + " min";
	}

	readonly property var idleEntries: [
		["lock_after", "Lock the screen after", "lock"],
		["screen_off_after", "Turn the screen off after", "monitor"],
		["sleep_battery_after", "Sleep on battery after", "battery-medium"],
		["sleep_ac_after", "Sleep plugged in after", "plug"]
	].filter(([key]) => root.idleDefaults[key] !== undefined).map(([key, label, icon]) => {
		var value = root.idleSaved[key] ?? root.idleDefaults[key];
		var times = [60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600, 7200, 14400];
		return {
			id: "idle:" + key, source: "idle", key: key, name: label, section: "idle", sub: "Timeouts", group: "Idle & sleep",
			label: label, desc: "Without input; Keep awake in Actions holds it off", keywords: "timeout suspend lock screen saver",
			kind: "enum", value: value, icon: icon,
			choices: times.concat(times.includes(value) ? [] : [value]).sort((a, b) => a - b).map(t => ({ label: duration(t), value: t })),
			apply: v => root.setIdle(key, v), isChanged: () => root.idleSaved[key] !== undefined, reset: () => root.setIdle(key, root.idleDefaults[key])
		};
	}).concat(Modes.batteryCareSupported ? [{
		id: "power:batterycare", source: "power", name: "Battery care", section: "idle", sub: "Battery", group: "Idle & sleep › Battery",
		label: "Battery care", desc: "Stops charging short of full to preserve battery health", keywords: "battery charge limit threshold conservation",
		kind: "bool", value: Modes.batteryCare, icon: "battery-medium",
		apply: () => Commands.script("battery-care")
	}] : [])

	readonly property var entries: displayEntries.concat(brightnessEntry, wallpaperEntries, uiEntries, prefEntries, desktopEntries, idleEntries, hyprEntries)

	function display(e: var): string {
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
			return hyprColorInput(String(e.value));
		return ["", "[[EMPTY]]"].includes(String(e.value)) ? (e.emptyLabel ?? "None") : String(e.value);
	}

	function hyprColorInput(reported: string): string {
		var m = /^([0-9a-f]{2})([0-9a-f]{6})\b/i.exec(reported.trim());
		return m ? "rgba(" + m[2] + m[1] + ")" : reported;
	}

	function swatch(e: var): string {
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

	function changed(e: var): bool {
		return e.isChanged ? e.isChanged() : false;
	}

	function parse(e: var, text: string): var {
		var t = text.trim();
		if (e.kind !== "int" && e.kind !== "float")
			return t;
		var n = Number(t.replace(",", "."));
		if (t === "" || isNaN(n))
			return undefined;
		if ((e.min !== null && e.min !== undefined && n < e.min) || (e.max !== null && e.max !== undefined && n > e.max))
			return undefined;
		return e.kind === "int" ? Math.round(n) : Number(n.toFixed(4));
	}

	function clamp(e: var, n: real): real {
		if (e.min !== null && e.min !== undefined)
			n = Math.max(e.min, n);
		if (e.max !== null && e.max !== undefined)
			n = Math.min(e.max, n);
		return e.kind === "float" ? Number(n.toFixed(4)) : n;
	}

	function stepped(e: var, delta: int): var {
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

	function set(e: var, value: var): void {
		root.lastError = "";
		if (value === undefined || String(value) === String(e.value))
			return;
		if (e.apply)
			e.apply(value);
	}

	function reset(e: var): void {
		if (changed(e) && e.reset)
			e.reset();
	}

	function resetAll(): void {
		if (Object.keys(root.saved).length > 0) {
			root.saved = {};
			reloadWhenSaved = true;
			write();
		}
		var outputs = Object.keys(root.savedDisplays);
		if (outputs.length > 0) {
			root.savedDisplays = {};
			root.pendingForget = root.pendingForget.concat(outputs);
			writeDisplays();
		}
		Prefs.resetAll();
		if (Object.keys(root.idleSaved).length > 0) {
			root.idleSaved = {};
			writeIdle();
		}
		if (uiEntries.some(e => changed(e)))
			uiApply.run(["--reset-all"], "*");
		if (Modes.nightStart !== Modes.defaultNightStart || Modes.dayStart !== Modes.defaultDayStart)
			Modes.setSchedule(Modes.defaultNightStart, Modes.defaultDayStart);
		if (root.bedtime && root.bedtime.at !== root.bedtime.def)
			setBedtime(root.bedtime.def);
	}

	// Single-flight Process that coalesces overlapping calls per key so distinct changes are never dropped.
	component CoalescedProc: Process {
		property string executable: ""
		property var queue: []
		signal settled(int code)

		function run(args: var, key): void {
			var k = key ?? "";
			if (running) {
				if (k === "*") {
					queue = [{ key: k, args: args }];
				} else {
					var rest = queue.filter(e => e.key !== k);
					rest.push({ key: k, args: args });
					queue = rest;
				}
				return;
			}
			command = [executable].concat(args);
			running = true;
		}

		onExited: code => {
			if (queue.length > 0) {
				var next = queue.shift();
				command = [executable].concat(next.args);
				running = true;
			} else {
				settled(code);
			}
		}
	}

	CoalescedProc {
		id: uiApply
		executable: Commands.bin + "apply-ui"
		stderr: StdioCollector {
			onStreamFinished: {
				if (this.text.trim() !== "")
					root.lastError = this.text.trim().split("\n").pop();
			}
		}
		onSettled: code => {
			if (code !== 0)
				uiDump.answer = undefined;
			if (!uiDump.running)
				uiDump.running = true;
		}
	}

	CoalescedProc {
		id: bedtimeSet
		executable: root.bedtimeBin
		onSettled: {
			if (!bedtimeGet.running)
				bedtimeGet.running = true;
		}
	}

	function setIdle(key: string, seconds: int): void {
		var next = Object.assign({}, root.idleSaved);
		if (seconds === root.idleDefaults[key])
			delete next[key];
		else
			next[key] = seconds;
		root.idleSaved = next;
		writeIdle();
	}

	function writeIdle(): void {
		idleFile.setText("# Written by the shell's settings (SUPER + S): hypridle's times in seconds, over\n"
			+ "# hypridle.conf's. A line taken out goes back to it.\n"
			+ Object.keys(root.idleSaved).sort().map(k => "$" + k + " = " + root.idleSaved[k] + "\n").join(""));
	}

	property bool reloadWhenSaved: false
	property var pendingForget: []

	function luaTree(name: string, value: string): string {
		return name.split(/[:.]/).reverse().reduce((inner, part) => "{ [" + LuaStore.quote(part) + "] = " + inner + " }", value);
	}

	function setHyprOption(name: string, value: var): void {
		root.hyprOptions = root.hyprOptions.map(o => o.name === name ? Object.assign({}, o, { current: value }) : o);
		var lit = LuaStore.literal(value);
		Hypr.evalLua("hl.config(" + luaTree(name, lit) + ")", said => {
			if (said === "ok") {
				var next = Object.assign({}, root.saved);
				next[name] = lit;
				root.saved = next;
				root.write();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
				describe.answer = undefined;
			}
			if (Hypr.evalQueue.length === 0 && !describe.running)
				describe.running = true;
		});
	}

	function resetHyprOption(name: string): void {
		var next = Object.assign({}, root.saved);
		delete next[name];
		root.saved = next;
		reloadWhenSaved = true;
		write();
	}

	function monitorCall(m: var, change: var): string {
		var out = displayOutput(m);
		var f = Object.assign({ mode: currentMode(m), position: m.x + "x" + m.y, scale: m.scale, transform: m.transform },
			root.savedDisplays[out]?.vrr !== undefined ? { vrr: root.savedDisplays[out].vrr } : {}, change);
		return "hl.monitor({ output = " + LuaStore.quote(out) + ", mode = " + LuaStore.quote(f.mode) + ", position = " + LuaStore.quote(f.position)
			+ ", scale = " + f.scale + ", transform = " + f.transform + (f.vrr !== undefined ? ", vrr = " + f.vrr : "") + " })";
	}

	function setDisplay(m: var, change: var): void {
		var out = displayOutput(m);
		Hypr.evalLua(monitorCall(m, change), said => {
			if (said === "ok") {
				var next = Object.assign({}, root.savedDisplays);
				next[out] = Object.assign({}, next[out], change);
				root.savedDisplays = next;
				root.writeDisplays();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
			}
			monitorsAfter.restart();
		});
	}

	function arrange(places: var): void {
		var calls = root.monitors.filter(m => places[displayOutput(m)] !== undefined).map(m => monitorCall(m, { position: places[displayOutput(m)] }));
		Hypr.evalLua(calls.join(" "), said => {
			if (said === "ok") {
				var next = Object.assign({}, root.savedDisplays);
				for (const o of Object.keys(places))
					next[o] = Object.assign({}, next[o], { position: places[o] });
				root.savedDisplays = next;
				root.writeDisplays();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
			}
			monitorsAfter.restart();
		});
	}

	function writeDisplays(): void {
		displaysFile.setText(LuaStore.formatTable(
			"-- Written by the shell's settings (SUPER + S): each screen's mode, scale, place, rotation\n"
			+ "-- and VRR (hyprland/monitors.lua). A line taken out goes back to the config's.\n", root.savedDisplays, false));
	}

	function write(): void {
		savedFile.setText(LuaStore.formatTable(
			"-- Written by the shell's settings (SUPER + S): Hyprland's options changed\n"
			+ "-- there (hyprland.lua). A line taken out goes back to the config's.\n", root.saved, true));
	}

	Process {
		id: bedtimeGet
		command: ["sh", "-c", "[ -x \"$0\" ] && exec \"$0\" get", root.bedtimeBin]
		stdout: StdioCollector {
			onStreamFinished: {
				var [at, def] = this.text.trim().split("\n");
				root.bedtime = at && def ? { at: Modes.padClock(at), def: Modes.padClock(def) } : null;
			}
		}
	}

	Process {
		id: describe
		property var answer
		command: ["hyprctl", "descriptions", "-j"]
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text === describe.answer)
					return;
				try {
					root.hyprOptions = JSON.parse(this.text);
					describe.answer = this.text;
				} catch (e) {
					root.lastError = "hyprctl descriptions: " + e;
				}
			}
		}
	}

	Process {
		id: uiDump
		property var answer
		command: [Commands.bin + "apply-ui", "--dump"]
		stdout: StdioCollector {
			onStreamFinished: {
				if (this.text === uiDump.answer)
					return;
				try {
					var d = JSON.parse(this.text);
					root.uiValues = d.values;
					root.uiChoices = d.choices;
					uiDump.answer = this.text;
				} catch (e) {
					root.lastError = "apply-ui --dump: " + e;
				}
			}
		}
	}

	Timer {
		id: monitorsAfter
		interval: 300
		onTriggered: Hyprland.refreshMonitors()
	}

	FileView {
		id: displaysFile
		path: root.configDir + "/hypr/displays.lua"
		blockLoading: true
		printErrors: false
		onSaved: {
			if (root.pendingForget.length === 0)
				return;
			var outputs = root.pendingForget;
			root.pendingForget = [];
			Hypr.evalLua("local m = require(\"hyprland.monitors\") " + outputs.map(o => "m.forget(" + LuaStore.quote(o) + ")").join(" "), () => monitorsAfter.restart());
		}
		onLoaded: root.savedDisplays = LuaStore.parseTable(this.text(), false)
	}

	FileView {
		id: savedFile
		path: root.savedPath
		blockLoading: true
		printErrors: false
		onSaved: {
			if (root.reloadWhenSaved) {
				root.reloadWhenSaved = false;
				Hypr.reload(() => { if (!describe.running) describe.running = true; });
			}
		}
		onLoaded: root.saved = LuaStore.parseTable(this.text(), true)
	}

	function idleTimes(text: string): var {
		var found = {};
		for (const line of text.split("\n")) {
			var m = /^\$(\w+)\s*=\s*(\d+)\s*$/.exec(line);
			if (m)
				found[m[1]] = Number(m[2]);
		}
		return found;
	}

	FileView {
		path: root.configDir + "/hypr/hypridle.conf"
		blockLoading: true
		printErrors: false
		onLoaded: root.idleDefaults = root.idleTimes(this.text())
	}

	FileView {
		id: idleFile
		path: root.configDir + "/hypr/idle.conf"
		blockLoading: true
		printErrors: false
		onLoaded: root.idleSaved = root.idleTimes(this.text())
		onSaved: { if (!idleRestart.running) idleRestart.running = true; }
	}

	Process {
		id: idleRestart
		command: ["systemctl", "--user", "try-restart", "hypridle.service"]
	}

	property var layouts: []

	FileView {
		path: "/usr/share/X11/xkb/rules/base.lst"
		printErrors: false
		onLoaded: {
			var text = this.text();
			var start = text.indexOf("! layout"), end = text.indexOf("!", start + 1);
			root.layouts = text.slice(start, end).split("\n").slice(1).map(l => /^\s+(\S+)\s+(.+)$/.exec(l)).filter(m => m)
				.map(m => ({ label: m[2].trim(), value: m[1] })).sort((a, b) => a.label.localeCompare(b.label));
		}
	}
}
