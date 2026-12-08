import "../.."
import "../../Search.js" as Search
import QtQuick

// Pages as other systems have them (Settings.pages), typing searches them all: Enter edits,
// ←/→ steps or goes in and out, blue was set here, Ctrl+R gives it back to the config, Esc steps out. What the
// picked setting does is said under the list. The screens' arrangement is a picture of its own.
LauncherPane {
	id: pane

	// "browse" the settings, "choose" from the choices of `editing`, "type" a value for it,
	// or "arrange" the screens.
	property string mode: "browse"
	property var editing: null
	// The page browsed: "" the first, a page's key, or "changed": what was set here.
	property string section: ""
	// Where browsing was, to come back to.
	property string browseQuery: ""
	property int browseIndex: 0

	readonly property string q: query.trim()
	// Live theme switcher inside Settings: list rows with wallpaper thumbnail + palette dots.
	readonly property bool pickingTheme: mode === "choose" && editing?.name === "theme.name"
	// Choices that are pictures (wallpapers): big tiles, three to a row.
	readonly property bool pictures: mode === "choose" && editing.choices.some(c => c.thumb && !c.palette)
	readonly property var current: mode === "browse" ? (list.items[list.currentIndex]?.entry ?? null) : editing
	property bool active: false
	readonly property bool onBrightness: active && current?.id === "display:brightness"
	onOnBrightnessChanged: Brightness.track("settings", onBrightness)
	Component.onDestruction: Brightness.track("settings", false)
	// Hidden, not made: each volume or brightness step makes Settings.entries again.
	readonly property var changedEntries: visible ? Settings.entries.filter(e => Settings.changed(e)) : []
	readonly property string sectionLabel: section === "changed" ? "Changed settings" : Settings.page(section)?.label ?? ""

	icon: mode === "browse" ? "settings" : mode === "arrange" ? "monitor" : pickingTheme ? "palette" : "pencil"
	grid: mode !== "type"
	backdropScale: pickingTheme ? 0.25 : 1
	editable: mode !== "arrange"
	placeholder: mode === "arrange" ? (arrangement.dirty ? "Enter: apply the arrangement · Esc: cancel" : "Arrange the screens")
		: pickingTheme ? "Switch theme…"
		: mode === "choose" ? "Pick " + editing.label.toLowerCase() + (editing.customHint ? ", " + editing.customHint : "") + "…"
		: mode === "type" ? "A value for " + editing.label.toLowerCase() + Settings.range(editing)
		: !Settings.loaded ? "Loading settings…"
		: section !== "" ? "Search " + sectionLabel.toLowerCase() + "…"
		: "Search settings…"
	preferredHeight: mode === "arrange" ? 380 : list.preferredHeight
	error: Settings.lastError
	canGoBack: mode !== "browse" || section !== ""

	function score(e: var): int {
		return Search.settingScore(e, q, true);
	}

	function step(delta: int, repeat: bool): void {
		if (mode === "arrange")
			arrangement.move(0, delta);
		else
			list.step(delta, repeat);
	}

	function tab(delta: int, repeat: bool): void {
		if (mode === "arrange")
			arrangement.choose(delta);
		else
			list.step(delta, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
		if (mode === "arrange") {
			arrangement.move(delta, 0);
			return;
		}
		// Among pictures, ← out from the first one.
		if (list.items[list.currentIndex]?.tiles && (delta > 0 || list.tileIndex > 0)) {
			list.stepTile(delta);
			return;
		}
		// A value steps; elsewhere → goes in (a page, the choices, a value to type), ← out.
		var e = mode === "browse" ? current : null;
		if (e && !e.stepless && Settings.stepped(e, delta) !== undefined) {
			list.keepIndex(() => Settings.set(e, Settings.stepped(e, delta)));
			return;
		}
		if (repeat)
			return;
		var row = list.items[list.currentIndex];
		if (delta < 0)
			back();
		else if (row && !row.confirm)
			list.activate();
	}

	function activate(): void {
		if (mode !== "arrange") {
			list.activate();
			return;
		}
		if (arrangement.dirty)
			Settings.arrange(arrangement.places());
		leave();
	}

	// Section opened with a back route on Panels.returnTo.
	property string returnSection: ""

	function back(): bool {
		if (mode !== "browse") {
			leave();
		} else if (Panels.returnTo && section === returnSection) {
			returnSection = "";
			return Panels.goBack();
		} else if (section !== "") {
			openSection("");
		} else {
			return false;
		}
		return true;
	}

	// Its tab clicked again: the first list.
	function home(): bool {
		if (mode === "browse" && section === "" && q === "")
			return false;
		mode = "browse";
		editing = null;
		openSection("");
		return true;
	}

	// Into a page (its own list, its own search), or back out to where it was opened from.
	// Back on the first list, the page left is picked again: found by its key, as "Changed
	// settings" may have come or gone meanwhile.
	function openSection(key: string): void {
		var from = section;
		section = key;
		pane.queryRequested("");
		Qt.callLater(() => list.currentIndex = key !== "" ? 0 : Math.max(0, list.items.findIndex(r => r.pageKey === from)));
	}

	// From the apps' search: the setting found by its name and edited, Esc back to that list.
	function edit(e: var): void {
		pane.queryRequested(e.label);
		Qt.callLater(() => {
			var i = list.items.findIndex(it => it.entry?.id === e.id);
			if (i === -1)
				return;
			list.currentIndex = i;
			enter(list.items[i].entry);
		});
	}

	function resetValue(): void {
		if (current)
			list.keepIndex(() => Settings.reset(current));
	}

	function opened(params): void {
		active = true;
		mode = "browse";
		editing = null;
		section = "";
		returnSection = "";
		Settings.clearError();
		Settings.refresh();
		Brightness.read();
		list.rewind();
		if (params?.edit) {
			edit(params.edit);
		} else if (params?.section) {
			if (params.back)
				returnSection = String(params.section);
			openSection(String(params.section));
		}
	}

	function closed(): void {
		active = false;
		mode = "browse";
		editing = null;
		section = "";
		returnSection = "";
	}

	function enter(e: var): void {
		if (mode === "type") {
			if (!Settings.commitText(editing, query))
				return;
			leave();
			return;
		}
		if (e.kind === "bool") {
			list.keepIndex(() => Settings.set(e, !e.value));
			return;
		}
		browseQuery = query;
		browseIndex = list.currentIndex;
		editing = e;
		if (e.kind === "arrange") {
			arrangement.load();
			mode = "arrange";
			Settings.clearError();
			pane.queryRequested("");
			return;
		}
		mode = e.kind === "enum" ? "choose" : "type";
		list.currentIndex = 0;
		// Pictures and themes open on the one set now.
		var now = e.kind === "enum" ? e.choices.findIndex(c => (c.thumb || c.palette) && c.value === e.value) : -1;
		if (now > 0)
			Qt.callLater(() => {
				if (pane.pictures) {
					list.currentIndex = Math.floor(now / list.tilesPerRow);
					list.tileIndex = now % list.tilesPerRow;
				} else {
					list.currentIndex = now;
				}
			});
		Settings.clearError();
		pane.queryRequested(mode === "type" ? Settings.inputText(e) : "");
		if (mode === "type")
			Qt.callLater(() => pane.selectAllRequested());
	}

	function pick(value: var): void {
		var live = Settings.entries.find(e => e.id === editing?.id) ?? editing;
		Settings.set(live, value);
		if (pickingTheme)
			editing = Object.assign({}, live, { value: value });
		else
			leave();
	}

	function leave(): void {
		mode = "browse";
		editing = null;
		pane.queryRequested(browseQuery);
		var index = browseIndex;
		Qt.callLater(() => list.currentIndex = index);
	}

	function page(label: string, icon: string, run: var): var {
		return { label: label, lineIcon: icon, run: run };
	}

	function openPage(key: string): var {
		return () => {
			pane.openSection(key);
			return false;
		};
	}

	// The pages, what was changed here first.
	function pageRows(): var {
		var rows = Settings.pages.map(p => Object.assign(page(p.label, p.icon, openPage(p.key)), { pageKey: p.key, chevron: true, desc: p.desc ?? "" }));
		if (changedEntries.length > 0)
			rows.unshift(Object.assign(page("Changed settings", "pencil", openPage("changed")), { pageKey: "changed", subtitle: String(changedEntries.length), chevron: true }));
		return rows;
	}

	// Quick jumps to network & Bluetooth pages when searching Settings.
	readonly property var actionLinks: [
		{ label: "Sound", subtitle: "Actions › Sound", lineIcon: "volume-2", chevron: true, keywords: "audio output input speakers headphones microphone mic", run: () => { Panels.open("actions", "sound"); return false; } },
		{ label: "Focus", subtitle: "Actions › Focus", lineIcon: "bell-off", chevron: true, keywords: "dnd do not disturb wallpaper black dim", run: () => { Panels.open("actions", "focus"); return false; } },
		{ label: "Wi-Fi", subtitle: "Actions › Wi-Fi", lineIcon: "wifi", chevron: true, keywords: "wifi wireless internet network", run: () => { Panels.open("actions", "wifi"); return false; } },
		{ label: "Bluetooth", subtitle: "Actions › Bluetooth", lineIcon: "bluetooth", chevron: true, keywords: "bluetooth headphones devices pair", run: () => { Panels.open("actions", "bluetooth"); return false; } }
	]

	// What a page has besides its settings, when nothing is typed.
	function extraRows(): var {
		if (section === "changed" && changedEntries.length > 0)
			return [Object.assign(page("Undo all", "rotate-cw", () => {
				Settings.resetAll();
				return false;
			}), { confirm: "undo all" })];
		if (section === "keyboard")
			return [Object.assign(page("Shortcuts", "keyboard", () => {
				Panels.open("launcher", "keys", { back: { panel: "launcher", mode: "settings", params: { section: "keyboard" } } });
				return false;
			}), { chevron: true })];
		return [];
	}

	onQueryChanged: {
		if (mode === "arrange" && query !== "")
			pane.queryRequested("");
		else if (mode !== "type")
			list.reset();
	}

	Arrangement {
		id: arrangement
		anchors.fill: parent
		visible: pane.mode === "arrange"
		onApplyRequested: pane.activate()
		onCancelRequested: pane.leave()
	}

	ResultList {
		id: list
		anchors.fill: parent
		visible: pane.mode !== "arrange"
		tilesPerRow: pane.pictures ? 3 : 6
		// A 16:9 picture as wide as a third, its name under it.
		tileHeight: pane.pictures ? Math.round((width / 3 - 16) * 9 / 16) + 44 : 84

		// Displays and audio answer later than the keypress: a new model would go back to the top.
		onRowsChanged: {
			if (rows === null)
				return;
			var index = currentIndex;
			items = rows;
			currentIndex = Math.min(index, count - 1);
		}

		// Hidden, nothing is made: each step of the volume keys made the whole list again.
		readonly property var rows: {
			if (!pane.visible)
				return null;
			if (pane.mode === "choose") {
				var liveEditing = Settings.entries.find(e => e.id === pane.editing?.id) ?? pane.editing;
				var activeVal = pane.pickingTheme ? Theme.ui.theme.name : liveEditing.value;
				var typed = liveEditing.custom ? liveEditing.custom(pane.q) : undefined;
				var made = v => ({ label: liveEditing.customLabel ? liveEditing.customLabel(v) : String(v), value: v, swatch: liveEditing.presets || liveEditing.custom && typeof v === "string" ? v : undefined });
				var choices = liveEditing.choices.concat(typed !== undefined && !liveEditing.choices.some(c => c.value === typed) ? [made(typed)] : []);
				var ranked = Search.rank(choices, c => typed !== undefined && c.value === typed ? -1000
					: Search.matchScore(pane.pickingTheme ? [[String(c.label), 0], [String(c.value), 4]] : [[String(c.label), 0]], pane.q));
				var picks = ranked.map(c => {
					var active = c.value === activeVal;
					return {
						label: String(c.label),
						// Themes highlight like the switcher; pictures/swatches say "Now"; plain choices show a check.
						subtitle: active ? (pane.pickingTheme ? "Active" : (c.thumb || c.swatch ? "Now" : "")) : "",
						accent: pane.pickingTheme && active,
						lineIcon: pane.pickingTheme ? (active ? "check" : "palette") : (c.thumb || c.swatch ? "" : active ? "check" : ""),
						thumb: c.thumb,
						swatch: c.swatch,
						palette: c.palette,
						run: () => {
							pane.pick(c.value);
							return false;
						}
					};
				});
				if (!pane.pictures)
					return picks;
				var lines = [];
				for (var i = 0; i < picks.length; i += tilesPerRow)
					lines.push({ label: "", tiles: picks.slice(i, i + tilesPerRow) });
				return lines;
			}
			if (pane.mode === "browse" && pane.q === "" && pane.section === "")
				return pane.pageRows();
			var all = pane.section === "" ? Settings.entries
				: pane.section === "changed" ? pane.changedEntries
				: Settings.pageEntries(pane.section);
			var shown = pane.mode === "type" || pane.mode === "arrange" ? [pane.editing] : Search.rank(all, e => pane.score(e));
			// On a page, with nothing typed, what it has besides its settings.
			var pages = pane.mode === "browse" && pane.section !== "" && pane.q === "" ? pane.extraRows() : [];
			var links = pane.mode === "browse" && pane.section === "" && pane.q !== "" ? Search.rank(pane.actionLinks, l => Search.itemScore(l, pane.q)) : [];
			return links.concat(pages, shown.map(e => ({
				label: e.label,
				subtitle: pane.section === "" && pane.mode === "browse" ? e.group : "",
				desc: pane.mode === "browse" ? () => Settings.describe(e) : "",
				heading: pane.q !== "" || pane.mode !== "browse" ? "" : pane.section === "changed" ? e.group : e.sub,
				lineIcon: e.icon,
				entry: e,
				setting: Settings.rowValue(e),
				run: () => {
					pane.enter(e);
					return false;
				}
			})));
		}

		emptyText: !Settings.loaded ? "Loading settings…" : pane.section === "changed" && pane.q === "" ? "Nothing changed" : "Nothing matches"
		emptyIcon: !Settings.loaded ? "" : pane.section === "changed" && pane.q === "" ? "check" : "search"
	}
}
