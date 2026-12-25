pragma Singleton
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Services.UPower
import QtQuick
import "widgets"
import "SettingsModel.js" as M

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

	property var allMonitors: []
	readonly property var monitors: {
		var live = Hyprland.monitors.values.map(m => m?.lastIpcObject).filter(m => m && m.name && m.name !== "FALLBACK");
		return allMonitors.length > 0 ? allMonitors.filter(m => !m.disabled) : live;
	}
	readonly property var displayMonitors: {
		var live = Hyprland.monitors.values.map(m => m?.lastIpcObject).filter(m => m && m.name && m.name !== "FALLBACK");
		return allMonitors.length > 0 ? allMonitors : live;
	}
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
		{ key: "desktop", label: "Desktop", icon: "layout-grid", keywords: "bar position quick actions clock focus record debug", desc: "Bar layout and position, quick actions, clock, weather, warm light, focus, recording and debug mode", subs: ["Bar", "Quick actions", "Clock", "Weather", "Warm light", "Focus", "Recording", "Debug"] },
		{ key: "apps", label: "Apps", icon: "package", keywords: "default apps browser editor pdf files image video audio hidden", desc: "Default apps for links and files, and hidden launcher entries", subs: ["Default apps", "Launcher"] },
		{ key: "quickapps", label: "Quick Apps", icon: "zap", keywords: "special workspaces scratchpad shortcuts hotkeys apps", desc: "Special workspace apps and SUPER+SHIFT shortcuts", subs: ["Configured", "Add"] },
		{ key: "windows", label: "Windows", icon: "app-window", desc: "Tiling layout, focus behavior and resizing" },
		{ key: "keyboard", label: "Keyboard", icon: "keyboard", desc: "Shortcuts, keyboard layout and key repeat", subs: ["", "Typing"] },
		{ key: "mouse", label: "Mouse & touchpad", icon: "mouse", desc: "Pointer speed, acceleration, scrolling and touchpad", subs: ["Mouse", "Touchpad", "Pointer"] },
		{ key: "idle", label: "Idle & sleep", icon: "hourglass", keywords: "battery power profile suspend lock screensaver", desc: "Screensaver, lock, screen off, sleep timeouts, power profile and battery care", subs: ["Screensaver", "Timeouts", "Power", "Battery"] },
		{ key: "advanced", label: "Advanced", icon: "code", keywords: "hyprland options", desc: "Theme colors and every Hyprland option" }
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
		"input:kb_options": { section: "keyboard", label: "Key remapping", icon: "keyboard", desc: "XKB options such as Caps Lock or Compose behavior",
			choices: [["", "None"], ["caps:escape", "Caps Lock as Escape"], ["caps:ctrl_modifier", "Caps Lock as Control"], ["caps:swapescape", "Swap Caps Lock and Escape"], ["compose:ralt", "Right Alt as Compose"]] },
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
		"spacing.edge_gaps": { section: "appearance", sub: "Windows", label: "Screen edge gaps", icon: "move", keywords: "outer gaps margin edge border", desc: "Keep space between windows, panels and the screen's edges" },
		"spacing.gaps_out": { section: "appearance", sub: "Windows", label: "Screen edge gap size", icon: "move", min: 4, max: 60, unit: "px", keywords: "outer gaps margin edge distance", desc: "Distance from screen edges for windows, bar, drawers and overlays" },
		"spacing.fill_single": { section: "appearance", sub: "Windows", label: "A lone window fills the screen", icon: "panel-top", desc: "Lone window fills the screen to the edges (ignores edge gaps while alone)" },
		"opacity.inactive": { section: "appearance", sub: "Windows", label: "Inactive window opacity", icon: "contrast", min: 0.5, max: 1, step: 0.05, unit: "%" },
		"opacity.dim_special": { section: "appearance", sub: "Windows", label: "Backdrop dim", icon: "contrast", min: 0, max: 0.7, step: 0.05, unit: "%", keywords: "dim special overlay scrim dark", desc: "How dark the desktop gets behind panels, the power menu and special workspaces" },
		"animation.duration": { section: "appearance", sub: "Effects", label: "Animation speed", icon: "activity", min: 100, max: 600, step: 10, unit: "ms", keywords: "animation speed duration ms snappy slow fast", desc: "Base duration for window, workspace and panel animations" },
		"font.family": { section: "appearance", sub: "Text", label: "Shell font", icon: "type", desc: "The bar, the panels and the lock screen" },
		"font.size": { section: "appearance", sub: "Text", label: "Shell font size", icon: "type", min: 10, max: 22, step: 1, unit: "px", keywords: "font size text scale", desc: "Base text size for the bar, launcher and drawers" },
		"font.mono": { section: "appearance", sub: "Text", label: "Monospace font", icon: "type", desc: "Terminals, clipboard snippets and hex values" },
		"font.ui": { section: "appearance", sub: "Text", label: "App font", icon: "type", desc: "GTK and Qt apps: the family and its size, as \"Adwaita Sans 12\"" },
		"theme.name": { section: "appearance", sub: "Colors", label: "Theme", icon: "palette", keywords: "colors palette appearance style", desc: "The desktop's colours, apps, terminal and Neovim too" },
		"theme.cursor": { section: "appearance", sub: "Pointer", label: "Cursor theme", icon: "mouse-pointer-2" },
		"font.size_cursor": { section: "appearance", sub: "Pointer", label: "Cursor size", icon: "mouse-pointer-2", sizes: [16, 20, 24, 32, 40, 48, 64] },
		"theme.icon": { section: "appearance", sub: "Apps", label: "Icon theme", icon: "palette" },
		"theme.gtk": { section: "appearance", sub: "Apps", label: "App theme", icon: "app-window", desc: "How GTK apps look" },
		"rounding.power": { sub: "Windows", label: "Corner shape", min: 1, max: 10, step: 0.5, desc: "2 is a circle's arc, higher is squarer, as on a phone" },
		"opacity.active": { sub: "Windows", label: "Active window opacity", min: 0.5, max: 1, step: 0.05, unit: "%" },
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

	function refreshMonitors(): void {
		Hyprland.refreshMonitors();
		monitorsProbe.run(["hyprctl", "monitors", "all", "-j"]);
	}

	function refresh(): void {
		if (!describe.running && hyprOptions.length === 0)
			describe.running = true;
		refreshMonitors();
		refreshUi(Object.keys(root.uiChoices).length === 0);
		Theme.refreshWallpapers();
		if (!bedtimeGet.running)
			bedtimeGet.running = true;
		defaultAppsGet.run([Commands.bin + "default-apps", "dump"]);
		refreshQuickApps();
	}

	Component.onCompleted: refresh()

	function humanize(text: string): string {
		var t = text.replace(/^col\./, "color ").replace(/^kb_/, "keyboard ").replace(/[._]/g, " ")
			.replace(/\b(vrr|vfr|dpms|hdr)\b/g, w => w.toUpperCase());
		return t.charAt(0).toUpperCase() + t.slice(1);
	}

	function groupOf(section: string, sub: string): string {
		var label = page(section)?.label ?? section;
		return label + (sub !== "" ? " › " + sub : "");
	}

	readonly property var uiEntries: uiValues.map(v => {
		var name = v.section + "." + v.key;
		var meta = uiMeta[name] ?? { sub: humanize(v.section), label: humanize(v.key) };
		var section = meta.section ?? "advanced";
		var choices = uiChoices[name] ? uiChoices[name].map(c => {
				if (typeof c !== "object")
					return { label: c, value: c };
				if (name === "theme.name") {
					var wallPath = Theme.wallpaperPathFor(c.wallpaper ?? "");
					return {
						label: c.label,
						value: c.value,
						thumb: wallPath ? Theme.wallpaperThumbUrl(wallPath) : "",
						wallpaperPath: wallPath,
						colors: c.colors ?? null,
						palette: c.palette
					};
				}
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
			icon: meta.icon ?? (meta.sub === "Theme colors" ? "droplet" : "app-window"),
			isChanged: () => v.before !== undefined && v.before !== null,
			reset: () => uiApply.run([Commands.bin + "apply-ui", "--reset=" + name], { key: name }),
			apply: val => {
				if (name === "spacing.edge_gaps" && val) {
					var curGap = root.uiValues.find(x => x.section === "spacing" && x.key === "gaps_out");
					if (curGap && Number(curGap.value) <= 0) {
						root.uiValues = root.uiValues.map(x => {
							if (x.section + "." + x.key === name)
								return Object.assign({}, x, { value: true, before: x.before ?? v.value });
							if (x.section === "spacing" && x.key === "gaps_out")
								return Object.assign({}, x, { value: 12, before: x.before ?? curGap.value });
							return x;
						});
						uiApply.run([Commands.bin + "apply-ui", "--set=spacing.edge_gaps=true", "--set=spacing.gaps_out=12"], { key: name });
						return;
					}
				}
				if (name === "spacing.gaps_out") {
					var edgeOff = root.uiValues.some(x => x.section === "spacing" && x.key === "edge_gaps" && !x.value);
					root.uiValues = root.uiValues.map(x => {
						if (x.section + "." + x.key === name)
							return Object.assign({}, x, { value: val, before: x.before ?? v.value });
						if (edgeOff && Number(val) > 0 && x.section === "spacing" && x.key === "edge_gaps")
							return Object.assign({}, x, { value: true, before: x.before ?? false });
						return x;
					});
					var argv = [Commands.bin + "apply-ui"];
					if (edgeOff && Number(val) > 0)
						argv.push("--set=spacing.edge_gaps=true");
					argv.push("--set=" + name + "=" + String(val));
					uiApply.run(argv, { key: name });
					return;
				}
				root.uiValues = root.uiValues.map(x => x.section + "." + x.key === name ? Object.assign({}, x, { value: val, before: x.before ?? v.value }) : x);
				uiApply.run([Commands.bin + "apply-ui", "--set=" + name + "=" + String(val)], { key: name });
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
			apply: val => root.setHyprOption(o.name, kind === "color" ? M.hyprColorInput(String(val)) : val)
		};
	}).sort((a, b) => a.order - b.order)

	// Separated from displayEntries so brightness key/slider ticks do not recompute scales(m).
	readonly property var brightnessEntry: Brightness.percent < 0 ? [] : [{
		id: "display:brightness", source: "display", keywords: "monitors screens backlight",
		name: "Brightness", section: "displays", sub: "Built-in display", group: "Displays › Built-in display",
		label: "Brightness", desc: "The built-in display's backlight",
		kind: "int", unit: "%", value: Brightness.percent, min: 0, max: 100, step: 5, icon: "sun",
		apply: v => Brightness.setPercent(v)
	}]

	function displayChanged(output: string, fields: var): bool {
		var list = output ? [root.savedDisplays[output] ?? {}] : Object.keys(root.savedDisplays)
			.filter(k => !M.isLayoutKey(k)).map(k => root.savedDisplays[k]);
		return list.some(d => fields.some(f => d[f] !== undefined));
	}

	function arrangementChanged(outputs: var): bool {
		var lkey = outputs.length > 1 ? M.layoutKey(outputs) : "";
		if (lkey !== "" && root.savedDisplays[lkey] !== undefined)
			return true;
		return outputs.some(o => root.savedDisplays[o]?.position !== undefined);
	}

	function resetArrangement(outputs: var): void {
		var lkey = outputs.length > 1 ? M.layoutKey(outputs) : "";
		var kept = Object.assign({}, root.savedDisplays);
		if (lkey !== "")
			delete kept[lkey];
		for (const o of outputs) {
			if (kept[o] && kept[o].position !== undefined) {
				var d = Object.assign({}, kept[o]);
				delete d.position;
				if (Object.keys(d).length === 0)
					delete kept[o];
				else
					kept[o] = d;
			}
		}
		root.savedDisplays = kept;
		root.pendingForget = root.pendingForget.concat(outputs);
		writeDisplays();
	}

	function resetDisplayFields(output: string, fields: var): void {
		var outputs = output ? [output] : Object.keys(root.savedDisplays)
			.filter(k => !M.isLayoutKey(k) && fields.some(f => root.savedDisplays[k][f] !== undefined));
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
		var activeMonitors = root.monitors.filter(m => M.isActiveMonitor(m));
		var activeOutputs = activeMonitors.map(m => M.displayOutput(m));
		var hasSavedPos = root.arrangementChanged(activeOutputs);
		var arrangementEntry = activeMonitors.length > 1 || hasSavedPos ? [{
			id: "display:arrangement", source: "display", name: "Arrangement", section: "displays", sub: "",
			group: "Displays", label: "Arrangement", desc: "Where the screens stand to each other",
			keywords: "monitors screens layout position arrange", kind: "arrange", icon: "layout-grid",
			value: activeMonitors.slice().sort((a, b) => a.x - b.x || a.y - b.y).map(m => M.displayName(m)).join(" · "),
			isChanged: () => root.arrangementChanged(activeOutputs),
			reset: () => root.resetArrangement(activeOutputs)
		}] : [];
		var showEnableToggle = root.displayMonitors.length > 1 || root.displayMonitors.some(m => m.disabled);
		return root.displayMonitors.reduce((list, m) => {
			if (!m.disabled && !M.isActiveMonitor(m))
				return list;
			var output = M.displayOutput(m);
			var sub = M.displayName(m);
			var saved = root.savedDisplays[output] ?? {};
			var item = (extra, fields) => Object.assign({
				source: "display", keywords: "monitors screens", output: output, section: "displays", sub: sub,
				group: "Displays › " + sub, desc: m.name + (m.description ? " · " + m.description : ""),
				kind: "enum", stepless: true,
				isChanged: () => root.displayChanged(output, fields),
				reset: () => root.resetDisplayFields(output, fields)
			}, extra);
			var toggleEntry = showEnableToggle ? [item({
				id: "display:" + m.name + ":enabled", name: m.name + " enabled", label: "Enabled",
				keywords: "monitors screens power off disable enable turn off", kind: "bool",
				value: !m.disabled, icon: "power",
				apply: v => root.setDisplayEnabled(m, !!v)
			}, ["disabled"])] : [];
			if (m.disabled)
				return list.concat(toggleEntry);
			var validScales = M.scales(m);
			var snapScale = v => M.snapScale(v);
			var modeNow = M.currentMode(m);
			var modes = (m.availableModes ?? []).map(s => s.replace(/Hz$/, ""));
			if (!modes.includes(modeNow))
				modes.unshift(modeNow);
			return list.concat(toggleEntry, [
				item({
					id: "display:" + m.name + ":mode", name: m.name + " mode", label: "Resolution and refresh",
					value: modeNow, icon: "monitor",
					choices: modes.map(s => ({ label: s.replace("x", "×").replace("@", " · ").replace(/\.00$/, "") + " Hz", value: s })),
					apply: v => root.setDisplay(m, { mode: v, scale: snapScale(m.scale) })
				}, ["mode", "scale"]),
				item({
					id: "display:" + m.name + ":scale", name: m.name + " scale", label: "Scale",
					value: snapScale(m.scale), icon: "sliders-horizontal", stepless: false, slider: true,
					choices: validScales.map(v => Math.abs(v - snapScale(m.scale)) < 0.005 ? snapScale(m.scale) : v).concat([snapScale(m.scale)]).filter((v, i, all) => all.indexOf(v) === i).sort((a, b) => a - b).map(v => ({ label: Math.round(v * 100) + "%", value: v })),
					customLabel: v => Math.round(v * 100) + "%",
					customHint: "or type one: 80%, 125%",
					custom: t => {
						var n = Number(t.replace("%", "").replace(",", ".").trim());
						if (t.trim() === "" || isNaN(n) || n <= 0)
							return undefined;
						n = n >= 10 ? n / 100 : n;
						return validScales.reduce((best, v) => Math.abs(v - n) < Math.abs(best - n) ? v : best, 1);
					},
					apply: v => root.setDisplay(m, { mode: modeNow, scale: snapScale(v) })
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
			entry("barPosition", "Bar", "Bar position", "Place the bar at the top or bottom edge of each screen", "panel-top", {
				kind: "enum", keywords: "top bottom edge dock bar position",
				choices: [{ label: "Top", value: "top" }, { label: "Bottom", value: "bottom" }]
			}),
			entry("barLauncher", "Bar", "Launcher button", "Show the search button at the start of the bar", "search",
				{ keywords: "bar search finder launcher icon" }),
			entry("barWorkspaces", "Bar", "Workspaces", "Show workspace dots on the bar", "layout-grid",
				{ keywords: "bar workspaces dots pager" }),
			entry("barSpecials", "Bar", "Special workspace icons", "Show open special workspace app indicators on the bar", "sparkles",
				{ keywords: "bar specials apps indicators" }),
			entry("barTray", "Bar", "System tray", "Show active tray icons on the bar", "package",
				{ keywords: "bar system tray icons" }),
			entry("barAudio", "Bar", "Audio indicator", "Show playing media and audio controls on the bar", "audio-lines",
				{ keywords: "bar audio sound media playing music player" }),
			entry("barBluetooth", "Bar", "Bluetooth indicator", "Show a Bluetooth icon on the bar while devices are connected", "bluetooth",
				{ keywords: "bar bluetooth connected icon" })
		].concat(Battery.present ? [
			entry("batteryIcon", "Bar", "Battery icon", "On the bar; turning off switches to percentage (with a bolt while charging)", "battery-medium"),
			entry("batteryPercent", "Bar", "Battery percentage", "Show the percentage on the bar, not only when Actions opens", "battery-medium")
		] : [], [
			entry("weather", "Bar", "Weather", "The temperature and the sky, a click for the forecast", "cloud-sun"),
			entry("clockSeconds", "Clock", "Seconds", "In the time on the bar", "clock"),
			entry("clockDate", "Clock", "Date", "Before the time on the bar", "calendar", {
				kind: "enum", keywords: "weekday day calendar",
				choices: [{ label: "Off", value: "off" }, { label: "4 Nov", value: "short" }, { label: "Wed 4 Nov", value: "full" }]
			}),
			entry("weatherCity", "Weather", "Location", "A town or a city; empty finds it from the network", "map-pin",
				{ kind: "text", emptyLabel: "Automatic", keywords: "city place forecast" }),
			entry("focusWallpaper", "Focus", "Plain Focus wallpaper", "Switch to a solid dark backdrop while Focus mode is on", "bell-off",
				{ keywords: "focus dnd background wallpaper" }),
			entry("focusDim", "Focus", "Dim inactive windows in Focus", "Darken unfocused windows further while Focus mode is on", "contrast",
				{ keywords: "focus dnd dim inactive" }),
			entry("recordAudio", "Recording", "Record system audio", "Capture desktop sound by default when recording", "volume-2",
				{ keywords: "record screen audio sound" }),
			entry("recordMic", "Recording", "Record microphone", "Capture microphone input by default when recording", "mic",
				{ keywords: "record screen microphone mic voice" }),
			entry("recordCam", "Recording", "Include webcam overlay", "Show the floating camera overlay by default when recording", "camera",
				{ keywords: "record screen camera webcam" })
		]);
	}

	function halfHours(from: int, to: int): var {
		var out = [];
		for (var t = from * 2; t <= to * 2; t++)
			out.push(String(Math.floor(t / 2)).padStart(2, "0") + ":" + (t % 2 ? "30" : "00"));
		return out;
	}

	readonly property var desktopEntries: {
		var night = (key, label, icon, times, value, defVal, apply, resetFn) => ({
			id: "nightlight:" + key, source: "nightlight", key: key, name: label, section: "desktop", sub: "Warm light",
			group: "Desktop › Warm light", label: label, icon: icon, kind: "enum", value: value, keywords: "warm light night light schedule blue light",
			desc: "On its own each day; the switch in Actions overrides it until the next change",
			choices: times.concat(times.includes(value) ? [] : [value]).map(t => ({ label: t, value: t })),
			apply: apply, isChanged: () => value !== defVal, reset: resetFn
		});
		return [
			{
				id: "actions:customize", source: "pref", name: "Customize quick actions", section: "desktop", sub: "Quick actions",
				group: "Desktop › Quick actions", label: "Quick action tiles", icon: "sliders-horizontal",
				desc: "Choose which tiles appear in Actions and reorder them",
				keywords: "quick actions tiles reorder customize panel",
				kind: "enum", stepless: true, value: "",
				valueText: Prefs.quickActionIds.length + " tiles",
				isChanged: () => Prefs.changed("quickActions"),
				reset: () => Prefs.reset("quickActions")
			},
			{
				id: "nightlight:strength", source: "nightlight", key: "strength", name: "Warm light strength",
				section: "desktop", sub: "Warm light", group: "Desktop › Warm light",
				label: "Strength", icon: "moon", kind: "int", unit: "%",
				// 100 K across 5500–2500 K is 3.33%: step 3 shifts exactly 100 K per keypress without stalling.
				value: Modes.nightLightStrength, min: 0, max: 100, step: 3,
				keywords: "warm night light strength kelvin temperature hyprsunset blue light",
				desc: "Color temperature when on (" + Modes.nightLightKelvin + " K)",
				apply: v => Modes.setNightLightKelvin(Modes.kelvinFor(v)),
				isChanged: () => Modes.nightLightKelvin !== Modes.defaultNightLightKelvin,
				reset: () => Modes.resetNightLightKelvin()
			},
			night("on", "Turns on at", "sunset", halfHours(16, 23), Modes.nightStart, Modes.defaultNightStart,
				v => Modes.setSchedule(v, Modes.dayStart), () => Modes.setSchedule(Modes.defaultNightStart, Modes.dayStart)),
			night("off", "Turns off at", "sunrise", halfHours(4, 10), Modes.dayStart, Modes.defaultDayStart,
				v => Modes.setSchedule(Modes.nightStart, v), () => Modes.setSchedule(Modes.nightStart, Modes.defaultDayStart))
		].concat(bedtimeEntries, [{
			id: "debug:mode", source: "debug", name: "Debug mode", section: "desktop", sub: "Debug", group: "Desktop › Debug",
			label: "Debug mode", icon: "bug", kind: "bool", value: Modes.debug, keywords: "debug errors warnings log diagnostics watch",
			desc: "Watch Quickshell, Hyprland, and session logs for runtime errors, notify, and write ~/.local/state/shell-debug/errors.jsonl",
			apply: v => Commands.script("shell-debug " + (v ? "on" : "off")),
			isChanged: () => Modes.debug,
			reset: () => Commands.script("shell-debug off")
		}, {
			id: "apps:hidden", source: "apps", name: "Hidden apps", section: "apps", sub: "Launcher", group: "Apps › Launcher",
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
			id: "bedtime", source: "bedtime", name: "Bedtime at", section: "desktop", sub: "Bedtime", group: "Desktop › Bedtime",
			label: "Bedtime at", icon: "moon", kind: "enum", value: bedtime.at, keywords: "bedtime curfew night sleep dim",
			desc: "Each night until 07:00, with a warning 15 minutes before",
			choices: times.concat(times.includes(bedtime.at) ? [] : [bedtime.at]).map(t => ({ label: t, value: t })),
			apply: v => setBedtime(v), isChanged: () => bedtime.at !== bedtime.def, reset: () => setBedtime(bedtime.def)
		}];
	}

	function setBedtime(at: string): void {
		root.bedtime = Object.assign({}, root.bedtime, { at: at });
		bedtimeSet.run([root.bedtimeBin, "set", at]);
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

	property var defaultApps: []
	readonly property var defaultAppEntries: defaultApps.map(a => ({
		id: "defaultapp:" + a.role, source: "defaultapp", name: a.label, section: "apps", sub: "Default apps",
		group: "Apps › Default apps", label: a.label, desc: a.desc, icon: a.icon,
		keywords: "default app handler mime " + a.role + " " + a.label.toLowerCase(),
		kind: "enum", stepless: true, value: a.value, choices: a.choices, emptyLabel: "Not set",
		apply: v => {
			root.defaultApps = root.defaultApps.map(x => x.role === a.role ? Object.assign({}, x, { value: v }) : x);
			defaultAppsSet.run([Commands.bin + "default-apps", "set", a.role, String(v)], { key: a.role });
		}
	}))

	property var quickAppsData: ({ specials: [], available: [], freeKeys: [] })

	function refreshQuickApps(): void {
		quickAppsDump.run([Commands.bin + "apply-apps", "--dump"]);
	}

	function setQuickAppKey(name: string, key: string): void {
		root.quickAppsData = M.quickAppWithKey(root.quickAppsData, name, key);
		quickAppsApply.run([Commands.bin + "apply-apps", "--set-key", name, key], { key: "key:" + name });
	}

	function setQuickAppApp(name: string, appName: string): void {
		var cur = (root.quickAppsData.specials ?? []).find(s => s.name === name);
		if (cur && cur.app === appName)
			return;
		root.quickAppsData = Object.assign({}, root.quickAppsData, {
			specials: (root.quickAppsData.specials ?? []).map(s => s.name === name ? Object.assign({}, s, { app: appName }) : s)
		});
		quickAppsApply.run([Commands.bin + "apply-apps", "--set-app", name, appName], { key: "app:" + name });
	}

	function addQuickApp(catId: string, appName: string): void {
		var argv = [Commands.bin + "apply-apps", "--add-special", catId];
		if (appName)
			argv.push("--app", appName);
		quickAppsApply.run(argv, { key: "add:" + catId });
	}

	function removeQuickApp(name: string): void {
		root.quickAppsData = M.quickAppWithout(root.quickAppsData, name);
		quickAppsApply.run([Commands.bin + "apply-apps", "--remove-special", name], { key: "rm:" + name });
	}

	readonly property var quickAppEntries: {
		var specials = quickAppsData.specials ?? [];
		var available = quickAppsData.available ?? [];
		var freeKeys = quickAppsData.freeKeys ?? [];
		var configured = specials.map(s => {
			var keys = s.fixed ? [] : M.quickAppKeys(s.key, freeKeys);
			var keyChoices = keys.map(k => ({ label: "SUPER+SHIFT+" + k, value: k, matchKey: k }));
			var appChoices = !s.fixed && Array.isArray(s.apps) && s.apps.length > 1
				? s.apps.map(a => ({ label: a, value: "app:" + a, active: a === s.app, heading: "App" }))
				: [];
			return {
				id: "quickapp:" + s.name,
				source: "quickapp",
				name: s.name,
				section: "quickapps",
				sub: "Configured",
				group: "Quick Apps › Configured",
				label: s.title,
				desc: s.fixed ? s.app + " · fixed" : s.app + " · Delete to remove",
				keywords: "quick app special workspace shortcut " + s.name + " " + s.app.toLowerCase() + " " + s.key.toLowerCase(),
				icon: s.icon || "app-window",
				kind: "enum",
				stepless: !!s.fixed,
				readOnly: !!s.fixed,
				value: s.key,
				valueText: s.fixed ? "SUPER+SHIFT+" + s.key : undefined,
				choices: s.fixed ? null : keyChoices,
				extraChoices: appChoices,
				remove: s.fixed ? null : () => root.removeQuickApp(s.name),
				apply: v => {
					var val = String(v);
					if (val.startsWith("app:"))
						root.setQuickAppApp(s.name, val.slice(4));
					else
						root.setQuickAppKey(s.name, val);
				}
			};
		});
		var addable = available.map(c => {
			var apps = Array.isArray(c.apps) ? c.apps : [];
			var singleApp = apps.length <= 1;
			return {
				id: "quickapp:add:" + c.id,
				source: "quickapp",
				name: "add " + c.id,
				section: "quickapps",
				sub: "Add",
				group: "Quick Apps › Add",
				label: "Add " + c.title,
				desc: apps.join(", ") + (c.key ? " · SUPER+SHIFT+" + c.key : ""),
				keywords: "add quick app special workspace preset catalog " + c.id + " " + apps.join(" ").toLowerCase(),
				icon: c.icon || "app-window",
				kind: "enum",
				stepless: true,
				value: "",
				valueText: singleApp ? "Add" : apps.length + " apps",
				choices: singleApp ? null : apps.map(a => ({ label: a, value: a })),
				directAdd: singleApp,
				directValue: apps[0] ?? c.id,
				apply: v => root.addQuickApp(c.id, singleApp ? (apps[0] ?? "") : String(v))
			};
		});
		return configured.concat(addable);
	}

	property bool powerProfilesAvailable: false
	readonly property string powerProfile: !powerProfilesAvailable ? ""
		: PowerProfiles.profile === PowerProfile.PowerSaver ? "power-saver"
		: PowerProfiles.profile === PowerProfile.Performance ? "performance"
		: "balanced"
	readonly property var powerProfileCycleOrder: !powerProfilesAvailable ? []
		: M.powerProfileOrder(
			PowerProfiles.hasPerformanceProfile,
			Battery.present,
			Battery.plugged,
			PowerProfiles.degradationReason !== PerformanceDegradationReason.None
		)
	readonly property var powerProfiles: !powerProfilesAvailable ? []
		: powerProfileCycleOrder.includes(powerProfile) || powerProfile === ""
			? powerProfileCycleOrder
			: powerProfileCycleOrder.concat([powerProfile])
	readonly property var powerProfileLabels: ({ "power-saver": "Power saver", balanced: "Balanced", performance: "Performance" })
	readonly property string powerProfileLabel: powerProfileLabels[powerProfile] ?? powerProfile
	function setPowerProfile(profile: string): void {
		if (!powerProfilesAvailable || !profile || profile === root.powerProfile)
			return;
		if (profile === "performance" && !powerProfileCycleOrder.includes("performance")) {
			root.lastError = "Performance mode is unavailable right now";
			return;
		}
		PowerProfiles.profile = profile === "power-saver" ? PowerProfile.PowerSaver
			: profile === "performance" ? PowerProfile.Performance
			: PowerProfile.Balanced;
	}
	function cyclePowerProfile(): void {
		if (root.powerProfileCycleOrder.length < 2)
			return;
		setPowerProfile(M.nextPowerProfile(root.powerProfile, root.powerProfileCycleOrder));
	}
	readonly property var powerProfileEntries: powerProfiles.length < 2 ? [] : [{
		id: "power:profile", source: "power", name: "Power profile", section: "idle", sub: "Power",
		group: "Idle & sleep › Power", label: "Power profile", icon: "gauge",
		desc: "Balances CPU performance, fan noise and battery life",
		keywords: "power profile performance balanced saver battery cpu tdp",
		kind: "enum", value: powerProfile,
		choices: powerProfiles.map(p => ({ label: powerProfileLabels[p] ?? p, value: p })),
		apply: v => root.setPowerProfile(String(v))
	}]

	readonly property var idleEntries: [
		{
			id: "pref:screensaverEnabled", source: "pref", key: "screensaverEnabled", name: "Screensaver",
			section: "idle", sub: "Screensaver", group: "Idle & sleep › Screensaver",
			label: "Screensaver", desc: "Use the generative screensaver when idle and on the lock screen (plain dark lock screen when off)",
			keywords: "screensaver idle lock topo animation", kind: "bool", value: Prefs.values.screensaverEnabled, icon: "terminal",
			apply: v => Prefs.set("screensaverEnabled", v), isChanged: () => Prefs.changed("screensaverEnabled"), reset: () => Prefs.reset("screensaverEnabled")
		}
	].concat(Battery.present ? [{
		id: "pref:screensaverOnBattery", source: "pref", key: "screensaverOnBattery", name: "Screensaver on battery",
		section: "idle", sub: "Screensaver", group: "Idle & sleep › Screensaver",
		label: "Run on battery", desc: "Also start the idle screensaver while on battery (locked screens turn off after 15 s on battery)",
		keywords: "screensaver battery unplugged idle power", kind: "bool", value: Prefs.values.screensaverOnBattery, icon: "battery-medium",
		apply: v => Prefs.set("screensaverOnBattery", v), isChanged: () => Prefs.changed("screensaverOnBattery"), reset: () => Prefs.reset("screensaverOnBattery")
	}] : [], [
		{
			id: "pref:screensaverStyle", source: "pref", key: "screensaverStyle", name: "Screensaver style",
			section: "idle", sub: "Screensaver", group: "Idle & sleep › Screensaver",
			label: "Screensaver style", desc: "Generative scene rendered on the screensaver and lock screen",
			keywords: "screensaver style lock theme topo constellation cascade ascii", kind: "enum", value: Prefs.values.screensaverStyle, icon: "sparkles",
			choices: [
				{ label: "Topographic", value: "topo" },
				{ label: "Orbital braille", value: "constellation" },
				{ label: "Telemetry cascade", value: "cascade" }
			],
			apply: v => Prefs.set("screensaverStyle", v), isChanged: () => Prefs.changed("screensaverStyle"), reset: () => Prefs.reset("screensaverStyle")
		},
		{
			id: "pref:screensaverClock", source: "pref", key: "screensaverClock", name: "Screensaver clock",
			section: "idle", sub: "Screensaver", group: "Idle & sleep › Screensaver",
			label: "Clock", desc: "Show a minimal clock in the bottom corner of the screensaver and lock screen",
			keywords: "screensaver clock lock time", kind: "bool", value: Prefs.values.screensaverClock, icon: "clock",
			apply: v => Prefs.set("screensaverClock", v), isChanged: () => Prefs.changed("screensaverClock"), reset: () => Prefs.reset("screensaverClock")
		},
		{
			id: "screensaver:preview", source: "screensaver", name: "Preview screensaver",
			section: "idle", sub: "Screensaver", group: "Idle & sleep › Screensaver",
			label: "Preview screensaver", desc: "Launch the screensaver now (press any key or move to wake)",
			keywords: "screensaver preview test launch", kind: "enum", stepless: true, value: "", valueText: "Launch", icon: "eye"
		}
	]).concat([
		["screensaver_after", "Start screensaver after", "terminal", "Screensaver"],
		["lock_after", "Lock the screen after", "lock", "Timeouts"],
		["screen_off_after", "Turn the screen off after", "monitor", "Timeouts"],
		["sleep_battery_after", "Sleep on battery after", "battery-medium", "Timeouts"],
		["sleep_ac_after", "Sleep plugged in after", "plug", "Timeouts"]
	].filter(([key]) => root.idleDefaults[key] !== undefined && (key !== "sleep_battery_after" || Battery.present)).map(([key, label, icon, sub]) => {
		var value = root.idleSaved[key] ?? root.idleDefaults[key];
		var times = [60, 120, 180, 240, 300, 600, 900, 1200, 1800, 2700, 3600, 7200, 14400];
		return {
			id: "idle:" + key, source: "idle", key: key, name: label, section: "idle", sub: sub, group: "Idle & sleep › " + sub,
			label: label, desc: "Without input; Keep awake in Actions holds it off", keywords: "timeout suspend lock screen saver",
			kind: "enum", value: value, icon: icon,
			choices: times.concat(times.includes(value) ? [] : [value]).sort((a, b) => a - b).map(t => ({ label: duration(t), value: t })),
			apply: v => root.setIdle(key, v), isChanged: () => root.idleSaved[key] !== undefined, reset: () => root.setIdle(key, root.idleDefaults[key])
		};
	}), powerProfileEntries, Modes.batteryCareSupported ? [{
		id: "power:batterycare", source: "power", name: "Battery care", section: "idle", sub: "Battery", group: "Idle & sleep › Battery",
		label: "Battery care", desc: "Stops charging short of full to preserve battery health", keywords: "battery charge limit threshold conservation",
		kind: "bool", value: Modes.batteryCare, icon: "battery-medium",
		apply: () => Commands.script("battery-care")
	}] : [])

	// Slider companion for font.ui ("Adwaita Sans 12") so GTK/Qt app font size can be scrubbed without typing.
	readonly property var appFontSizeEntry: {
		var uiFont = uiValues.find(v => v.section === "font" && v.key === "ui");
		if (!uiFont)
			return [];
		var m = /^(.*?)\s+(\d+(?:\.\d+)?)$/.exec(String(uiFont.value ?? "").trim());
		var family = m ? m[1] : "Adwaita Sans";
		var curSize = m ? Math.round(Number(m[2])) : 12;
		var beforeMatch = uiFont.before ? /^(.*?)\s+(\d+(?:\.\d+)?)$/.exec(String(uiFont.before).trim()) : null;
		var beforeSize = beforeMatch ? Math.round(Number(beforeMatch[2])) : null;
		return [{
			id: "ui:font.ui_size", source: "ui", name: "font.ui_size", section: "appearance", sub: "Text",
			group: groupOf("appearance", "Text"), label: "App font size", unit: "pt",
			desc: "Text size for GTK and Qt apps (keeps " + family + ")",
			keywords: "font size text scale gtk qt app display",
			kind: "int", stepless: false, value: curSize, min: 8, max: 20, step: 1, icon: "type",
			isChanged: () => beforeSize !== null && beforeSize !== curSize,
			reset: () => {
				if (beforeSize !== null) {
					var restored = family + " " + beforeSize;
					root.uiValues = root.uiValues.map(x => x.section === "font" && x.key === "ui" ? Object.assign({}, x, { value: restored }) : x);
					uiApply.run([Commands.bin + "apply-ui", "--set=font.ui=" + restored], { key: "font.ui" });
				}
			},
			apply: val => {
				var next = family + " " + Math.round(val);
				root.uiValues = root.uiValues.map(x => x.section === "font" && x.key === "ui" ? Object.assign({}, x, { value: next, before: x.before ?? uiFont.value }) : x);
				uiApply.run([Commands.bin + "apply-ui", "--set=font.ui=" + next], { key: "font.ui" });
			}
		}];
	}

	readonly property var entries: displayEntries.concat(brightnessEntry, wallpaperEntries, uiEntries, appFontSizeEntry, defaultAppEntries, quickAppEntries, prefEntries, desktopEntries, idleEntries, hyprEntries)

	function inputText(e: var): string { return M.inputText(e); }
	function range(e: var): string { return M.range(e); }
	function describe(e: var): string { return M.describe(e); }
	function changed(e: var): bool { return e.isChanged ? e.isChanged() : false; }
	function stepped(e: var, delta: int): var { return M.stepped(e, delta); }
	function clearError(): void { root.lastError = ""; }

	// View-ready descriptor for ResultList so it stays decoupled from Settings.
	function rowValue(e: var): var {
		return {
			kind: e.kind, value: e.value, min: e.min, max: e.max, step: e.step, stepless: !!e.stepless,
			slider: !!e.slider, choices: e.slider ? e.choices : null,
			changed: changed(e), swatch: M.swatch(e), display: M.display(e),
			stepBy: delta => {
				var next = M.stepped(e, delta);
				if (next !== undefined)
					set(e, next);
			},
			setValue: val => set(e, val),
		};
	}

	function commitText(e: var, raw: string): bool {
		var value = M.parse(e, raw);
		if (value === undefined) {
			root.lastError = "Not a value " + e.label.toLowerCase() + " can take" + M.range(e);
			return false;
		}
		set(e, value);
		return true;
	}

	function set(e: var, value: var): void {
		root.lastError = "";
		if (value === undefined || String(value) === String(e.value))
			return;
		if (e.apply)
			e.apply(value);
	}

	function reset(e: var): void {
		root.lastError = "";
		if (changed(e) && e.reset)
			e.reset();
	}

	function resetAll(): void {
		root.lastError = "";
		if (Object.keys(root.saved).length > 0) {
			root.saved = {};
			reloadWhenSaved = true;
			write();
		}
		var outputSet = {};
		for (const k of Object.keys(root.savedDisplays)) {
			if (M.isLayoutKey(k)) {
				for (const o of Object.keys(root.savedDisplays[k] ?? {}))
					outputSet[o] = true;
			} else {
				outputSet[k] = true;
			}
		}
		var outputs = Object.keys(outputSet);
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
			uiApply.run([Commands.bin + "apply-ui", "--reset-all"], { key: "*" });
		if (Modes.nightLightKelvin !== Modes.defaultNightLightKelvin)
			Modes.resetNightLightKelvin();
		if (Modes.nightStart !== Modes.defaultNightStart || Modes.dayStart !== Modes.defaultDayStart)
			Modes.setSchedule(Modes.defaultNightStart, Modes.defaultDayStart);
		if (root.bedtime && root.bedtime.at !== root.bedtime.def)
			setBedtime(root.bedtime.def);
	}

	CommandRunner {
		id: uiApply
		onFinished: (code, out, err) => {
			if (err.trim() !== "")
				root.lastError = err.trim().split("\n").pop();
		}
		onSettled: code => {
			if (code !== 0)
				uiDump.answer = undefined;
			root.refreshUi(Object.keys(root.uiChoices).length === 0);
		}
	}

	CommandRunner {
		id: bedtimeSet
		onSettled: {
			if (!bedtimeGet.running)
				bedtimeGet.running = true;
		}
	}

	CommandRunner {
		id: defaultAppsGet
		mode: "replace"
		onFinished: (code, out) => {
			if (code !== 0 || out.trim() === "")
				return;
			try {
				var parsed = JSON.parse(out);
				root.defaultApps = Array.isArray(parsed) ? parsed : [];
			} catch (e) {
				root.lastError = "default-apps: " + e;
			}
		}
	}

	CommandRunner {
		id: defaultAppsSet
		onFinished: (code, out, err) => {
			if (code !== 0)
				root.lastError = (err || out).trim() || "Could not update default app";
		}
		onSettled: defaultAppsGet.run([Commands.bin + "default-apps", "dump"])
	}

	CommandRunner {
		id: quickAppsDump
		mode: "replace"
		onFinished: (code, out) => {
			if (code !== 0 || out.trim() === "")
				return;
			try {
				var parsed = JSON.parse(out);
				if (parsed && Array.isArray(parsed.specials))
					root.quickAppsData = parsed;
			} catch (e) {
				root.lastError = "apply-apps: " + e;
			}
		}
	}

	CommandRunner {
		id: quickAppsApply
		mode: "latest"
		onFinished: (code, out, err) => {
			if (code !== 0)
				root.lastError = (err || out).trim().split("\n").pop() || "Could not update quick apps";
		}
		onSettled: root.refreshQuickApps()
	}

	Connections {
		target: Prefs
		function onSpecialsChanged() {
			root.refreshQuickApps();
		}
	}

	Process {
		id: powerProfilesProbe
		running: true
		command: ["systemctl", "is-active", "--quiet", "power-profiles-daemon.service"]
		onExited: code => { root.powerProfilesAvailable = code === 0; }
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
		idleFile.setText(M.formatIdle(root.idleSaved));
	}

	property bool reloadWhenSaved: false
	property var pendingForget: []

	function setHyprOption(name: string, value: var): void {
		root.hyprOptions = root.hyprOptions.map(o => o.name === name ? Object.assign({}, o, { current: value }) : o);
		var lit = M.literal(value);
		Hypr.evalLua("hl.config(" + M.luaTree(name, lit) + ")", said => {
			if (said === "ok") {
				var next = Object.assign({}, root.saved);
				next[name] = lit;
				root.saved = next;
				root.write();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
				describe.answer = undefined;
			}
			if (!Hypr.evalBusy && !describe.running)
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

	Connections {
		target: Hypr
		function onMonitorsChanged() {
			monitorsAfter.restart();
		}
	}

	CommandRunner {
		id: monitorsProbe
		mode: "replace"
		onFinished: (code, out) => {
			if (code !== 0 || out.trim() === "")
				return;
			try {
				var parsed = JSON.parse(out);
				if (Array.isArray(parsed))
					root.allMonitors = parsed.filter(m => m && m.name && m.name !== "FALLBACK");
			} catch (e) {
				root.lastError = "hyprctl monitors: " + e;
			}
		}
	}

	function setDisplayEnabled(m: var, enabled: bool): void {
		var out = M.displayOutput(m);
		var active = root.monitors.filter(x => M.isActiveMonitor(x));
		if (!enabled && active.length <= 1) {
			root.lastError = "Can't disable the only active display";
			return;
		}
		var placeCall = ' local w = require("hyprland.workspaces") if w.place then w.place() end';
		var lua = enabled
			? M.monitorCall(m, root.savedDisplays, { disabled: false, position: "auto" }) + placeCall
			: M.monitorCall(m, root.savedDisplays, { disabled: true }) + placeCall;
		Hypr.evalLua(lua, said => {
			if (said === "ok") {
				var next = Object.assign({}, root.savedDisplays);
				if (enabled) {
					if (next[out]) {
						var d = Object.assign({}, next[out]);
						delete d.disabled;
						if (Object.keys(d).length === 0)
							delete next[out];
						else
							next[out] = d;
					}
				} else {
					next[out] = Object.assign({}, next[out], { disabled: true });
				}
				root.savedDisplays = next;
				root.writeDisplays();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
			}
			monitorsAfter.restart();
		});
	}

	function setDisplay(m: var, change: var): void {
		var out = M.displayOutput(m);
		var active = root.monitors.filter(x => M.isActiveMonitor(x));
		var resizes = change.scale !== undefined || change.mode !== undefined || change.transform !== undefined;
		var reflowed = null;
		if (resizes && active.length > 1) {
			var rects = active.map(x => {
				var sz = M.logicalSize(x);
				return { output: M.displayOutput(x), x: x.x, y: x.y, w: sz.w, h: sz.h };
			});
			reflowed = M.reflowLayout(rects, out, M.logicalSize(m, change));
		}
		var posByOut = {};
		if (reflowed) {
			for (const r of reflowed)
				posByOut[r.output] = r.x + "x" + r.y;
		}
		var calls = reflowed
			? active.map(x => {
				var xo = M.displayOutput(x);
				var patch = xo === out ? Object.assign({}, change, { position: posByOut[xo] }) : { position: posByOut[xo] };
				return M.monitorCall(x, root.savedDisplays, patch);
			})
			: [M.monitorCall(m, root.savedDisplays, change)];
		Hypr.evalLua(calls.join(" "), said => {
			if (said === "ok") {
				var next = Object.assign({}, root.savedDisplays);
				next[out] = Object.assign({}, next[out], change);
				if (reflowed) {
					var keys = Object.keys(posByOut).sort();
					var layout = {};
					for (const k of keys)
						layout[k] = posByOut[k];
					next[M.layoutKey(keys)] = layout;
				}
				root.savedDisplays = next;
				root.writeDisplays();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
			}
			monitorsAfter.restart();
		});
	}

	function arrange(places: var): void {
		var targets = root.monitors.filter(m => places[M.displayOutput(m)] !== undefined);
		var rects = targets.map(m => {
			var parts = String(places[M.displayOutput(m)]).split("x").map(Number);
			var sz = M.logicalSize(m);
			return { x: parts[0], y: parts[1], w: sz.w, h: sz.h };
		});
		if (rects.length > 1 && !M.layoutValid(rects)) {
			root.lastError = "Screens must touch without overlapping";
			return;
		}
		var calls = targets.map(m => M.monitorCall(m, root.savedDisplays, { position: places[M.displayOutput(m)] }));
		Hypr.evalLua(calls.join(" "), said => {
			if (said === "ok") {
				var next = Object.assign({}, root.savedDisplays);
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
				next[M.layoutKey(keys)] = layout;
				root.savedDisplays = next;
				root.writeDisplays();
			} else {
				root.lastError = said.replace(/^error: .*?:1: /, "");
			}
			monitorsAfter.restart();
		});
	}

	function writeDisplays(): void {
		displaysFile.setText(M.formatTable(
			"-- Written by the shell's settings: each screen's mode, scale, place, rotation\n"
			+ "-- and VRR (hyprland/workspaces.lua). A line taken out goes back to the config's.\n", root.savedDisplays, false));
	}

	function write(): void {
		savedFile.setText(M.formatTable(
			"-- Written by the shell's settings: Hyprland's options changed\n"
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

	function refreshUi(withChoices: bool): void {
		uiDump.run([Commands.bin + "apply-ui", withChoices ? "--dump" : "--dump-values"]);
	}

	CommandRunner {
		id: uiDump
		property var answer
		onFinished: (code, out) => {
			if (code !== 0 || out === uiDump.answer)
				return;
			try {
				var d = JSON.parse(out);
				root.uiValues = d.values;
				if (d.choices)
					root.uiChoices = d.choices;
				else if (d.accents)
					root.uiChoices = Object.assign({}, root.uiChoices, { accents: d.accents });
				uiDump.answer = out;
			} catch (e) {
				root.lastError = "apply-ui --dump: " + e;
			}
		}
	}

	Timer {
		id: monitorsAfter
		interval: 300
		onTriggered: root.refreshMonitors()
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
			Hypr.evalLua("local m = require(\"hyprland.workspaces\") " + outputs.map(o => "m.forget(" + M.quote(o) + ")").join(" "), () => monitorsAfter.restart());
		}
		onLoaded: root.savedDisplays = M.parseTable(this.text(), false)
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
		onLoaded: root.saved = M.parseTable(this.text(), true)
	}

	FileView {
		path: root.configDir + "/hypr/hypridle.conf"
		blockLoading: true
		printErrors: false
		onLoaded: root.idleDefaults = M.parseIdle(this.text())
	}

	FileView {
		id: idleFile
		path: root.configDir + "/hypr/idle.conf"
		blockLoading: true
		printErrors: false
		onLoaded: root.idleSaved = M.parseIdle(this.text())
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
		onLoaded: root.layouts = M.parseXkbLayouts(this.text())
	}
}
