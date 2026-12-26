import "../.."
import "../../widgets"
import "../../Search.js" as Search
import QtQuick

// Pages as other systems have them (Settings.pages), typing searches them all: Enter edits,
// ←/→ steps or goes in and out, blue was set here, Ctrl+R gives it back to the config, Esc steps out. What the
// picked setting does is said under the list. The screens' arrangement is a picture of its own.
LauncherPane {
	id: pane

	// "browse" the settings, "choose" from the choices of `editing`, "type" a value for it,
	// "bind" a Quick App shortcut key, or "arrange" the screens.
	property string mode: "browse"
	property var editing: null
	// The page browsed: "" the first, a page's key, or "changed": what was set here.
	property string section: ""
	// Where browsing was, to come back to.
	property string browseQuery: ""
	property int browseIndex: 0

	readonly property string q: query.trim()
	readonly property var current: mode === "browse" ? (list.items[list.currentIndex]?.entry ?? null) : editing
	property bool active: false
	readonly property bool onBrightness: active && current?.id === "display:brightness"
	onOnBrightnessChanged: Brightness.track("settings", onBrightness)
	Component.onDestruction: Brightness.track("settings", false)
	// Hidden, not made: each volume or brightness step makes Settings.entries again.
	readonly property var changedEntries: visible ? Settings.entries.filter(e => Settings.changed(e)) : []
	readonly property string sectionLabel: section === "changed" ? "Changed settings" : Settings.page(section)?.label ?? ""

	icon: mode === "browse" ? "settings" : mode === "arrange" ? "monitor" : mode === "bind" ? "keyboard" : "pencil"
	grid: mode !== "type" && mode !== "bind"
	editable: mode !== "arrange" && mode !== "bind"
	placeholder: mode === "arrange" ? (arrangement.dirty ? "Enter: apply the arrangement · Esc: cancel" : "Arrange the screens")
		: mode === "bind" ? "Press A–Z for " + (editing?.label ?? "shortcut") + " · Esc: cancel"
		: mode === "choose" ? "Pick " + (editing?.label ?? "").toLowerCase() + (editing?.customHint ? ", " + editing.customHint : "") + "…"
		: mode === "type" ? "A value for " + (editing?.label ?? "").toLowerCase() + (editing ? Settings.range(editing) : "")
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
		if (arrangement.dirty) {
			if (arrangement.apart)
				return;
			Settings.arrange(arrangement.places());
		}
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
		removal.reset();
		section = key;
		pane.queryRequested("");
		Qt.callLater(() => list.currentIndex = key !== "" ? 0 : Math.max(0, list.items.findIndex(r => r.pageKey === from)));
	}

	// From the apps' search: open the setting's own section and edit it directly so Esc
	// lands in the same Settings page as navigating there manually.
	function edit(e: var): void {
		section = e.section ?? "";
		pane.queryRequested("");
		Qt.callLater(() => {
			var i = list.items.findIndex(it => it.entry?.id === e.id);
			list.currentIndex = Math.max(0, i);
			enter(i >= 0 ? list.items[i].entry : e);
		});
	}

	function resetValue(): void {
		if (current)
			list.keepIndex(() => Settings.reset(current));
	}

	function removeValue(): void {
		if (mode !== "browse" || !current?.remove)
			return;
		if (!removal.ask(current.id, false))
			return;
		var fn = current.remove;
		list.keepIndex(() => fn());
	}

	Confirm {
		id: removal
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
		removal.reset();
	}

	function captureKey(event): bool {
		if (mode !== "bind")
			return false;
		if (event.key === Qt.Key_Escape) {
			Settings.clearError();
			leave();
			return true;
		}
		if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
			return true;
		if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z) {
			var letter = String.fromCharCode(65 + (event.key - Qt.Key_A));
			if (letter === String(editing?.value ?? "").toUpperCase()) {
				Settings.clearError();
				leave();
				return true;
			}
			if (Settings.bindQuickAppKey(editing.name, letter))
				leave();
			return true;
		}
		return true;
	}

	function enter(e: var): void {
		removal.reset();
		if (mode === "type") {
			if (!Settings.commitText(editing, query))
				return;
			leave();
			return;
		}
		if (e.readOnly)
			return;
		if (e.directAdd) {
			list.keepIndex(() => Settings.set(e, e.directValue ?? e.id));
			return;
		}
		if (e.kind === "bool") {
			list.keepIndex(() => Settings.set(e, !e.value));
			return;
		}
		if (e.id === "screensaver:preview") {
			Panels.startScreensaver();
			return;
		}
		if (e.id === "actions:customize") {
			Panels.open("actions", "customize", {
				back: { panel: "launcher", mode: "settings", params: { section: section || "desktop" } }
			});
			return;
		}
		if (e.name === "theme.name" || e.id === "wallpaper" || e.name === "colors.accent_blue" || e.name === "colors.accent_purple") {
			var lookMode = e.id === "wallpaper" ? "wallpaper"
				: e.name === "colors.accent_blue" ? "accent"
				: e.name === "colors.accent_purple" ? "accent2" : "theme";
			Panels.open("look", lookMode, {
				back: { panel: "launcher", mode: "settings", params: { section: section || "appearance" } }
			});
			return;
		}
		if (e.kind === "shortcut") {
			browseQuery = query;
			browseIndex = list.currentIndex;
			editing = e;
			mode = "bind";
			Settings.clearError();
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
		Settings.clearError();
		pane.queryRequested(mode === "type" ? Settings.inputText(e) : "");
		if (mode === "type")
			Qt.callLater(() => pane.selectAllRequested());
	}

	function pick(value: var): void {
		var live = Settings.entries.find(e => e.id === editing?.id) ?? editing;
		Settings.set(live, value);
		leave();
	}

	function leave(): void {
		mode = "browse";
		editing = null;
		pane.queryRequested(browseQuery);
		var index = browseIndex;
		Qt.callLater(() => list.currentIndex = list.count > 0 ? Math.max(0, Math.min(index, list.count - 1)) : 0);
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
		var rows = Settings.pages.map(p => Object.assign(page(p.label, p.icon, openPage(p.key)), { pageKey: p.key, chevron: true, desc: p.desc ?? "", alwaysDesc: true }));
		if (changedEntries.length > 0)
			rows.unshift(Object.assign(page("Changed settings", "pencil", openPage("changed")), { pageKey: "changed", subtitle: String(changedEntries.length), chevron: true }));
		return rows;
	}

	// Quick jumps to network & Bluetooth pages when searching Settings.
	readonly property var actionLinks: [
		{ label: "Sound", subtitle: "Actions › Sound", lineIcon: "volume-2", chevron: true, keywords: "audio output input speakers headphones microphone mic", run: () => { Panels.open("actions", "sound"); return false; } },
		{ label: "Focus", subtitle: "Actions › Focus", lineIcon: "bell-off", chevron: true, keywords: "dnd do not disturb wallpaper black dim", run: () => { Panels.open("actions", "focus"); return false; } },
		{ label: "Network", subtitle: "Actions › Network", lineIcon: "wifi", chevron: true, keywords: "wifi wireless internet network dns vpn tailscale", run: () => { Panels.open("actions", "network"); return false; } },
		{ label: "Bluetooth", subtitle: "Actions › Bluetooth", lineIcon: "bluetooth", chevron: true, keywords: "bluetooth headphones devices pair", run: () => { Panels.open("actions", "bluetooth"); return false; } }
	]

	// What a page has besides its settings, when nothing is typed.
	function extraRows(): var {
		if (section === "changed" && changedEntries.length > 0)
			return [Object.assign(page("Undo all", "rotate-cw", () => {
				Settings.resetAll();
				return false;
			}), { confirm: "undo all" })];
		if (section === "displays")
			return [Object.assign(page("Font & text size", "type", () => {
				pane.openSection("appearance");
				Qt.callLater(() => pane.queryRequested("font size"));
				return false;
			}), { chevron: true, desc: "Shell and app font size sliders" })];
		if (section === "keyboard")
			return [Object.assign(page("Shortcuts", "keyboard", () => {
				Panels.open("launcher", "keys", { back: { panel: "launcher", mode: "settings", params: { section: "keyboard" } } });
				return false;
			}), { chevron: true })];
		return [];
	}

	onQueryChanged: {
		removal.reset();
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
		armedId: removal.armed
		armedText: "Delete again to remove"
		onCurrentIndexChanged: removal.reset()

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
				if (!liveEditing)
					return [];
				var activeVal = liveEditing.value;
				var typed = liveEditing.custom ? liveEditing.custom(pane.q) : undefined;
				var made = v => ({ label: liveEditing.customLabel ? liveEditing.customLabel(v) : String(v), value: v, swatch: liveEditing.presets || liveEditing.custom && typeof v === "string" ? v : undefined });
				var baseChoices = Array.isArray(liveEditing.choices) ? liveEditing.choices : [];
				var extras = Array.isArray(liveEditing.extraChoices) ? liveEditing.extraChoices : [];
				var hasExtras = extras.length > 0 || !!liveEditing.remove;
				var primary = baseChoices.map(c => hasExtras ? Object.assign({ heading: "Shortcut" }, c) : c);
				var removeChoice = liveEditing.remove ? [{
					label: "Remove " + liveEditing.label,
					value: "__remove__",
					lineIcon: "trash",
					heading: "Remove",
					confirm: "remove " + liveEditing.label.toLowerCase(),
					isRemove: true
				}] : [];
				var choices = primary.concat(typed !== undefined && !baseChoices.some(c => c.value === typed) ? [made(typed)] : [], extras, removeChoice);
				var ranked = Search.rank(choices, c => typed !== undefined && c.value === typed ? -1000
					: c.matchKey && pane.q.length === 1 && c.matchKey === pane.q.toUpperCase() ? -100
					: Search.matchScore([[String(c.label), 0]], pane.q));
				return ranked.map(c => {
					var active = c.active !== undefined ? !!c.active : c.value === activeVal;
					return {
						label: String(c.label),
						subtitle: active && c.swatch ? "Now" : "",
						heading: pane.q !== "" ? "" : (c.heading ?? ""),
						lineIcon: c.lineIcon ? c.lineIcon : c.swatch ? "" : active ? "check" : "",
						swatch: c.swatch,
						confirm: c.confirm,
						run: () => {
							if (c.isRemove) {
								liveEditing.remove();
								pane.leave();
							} else {
								pane.pick(c.value);
							}
							return false;
						}
					};
				});
			}
			if (pane.mode === "browse" && pane.q === "" && pane.section === "")
				return pane.pageRows();
			var all = pane.section === "" ? Settings.entries
				: pane.section === "changed" ? pane.changedEntries
				: Settings.pageEntries(pane.section);
			var shown = pane.mode === "type" || pane.mode === "arrange" ? (pane.editing ? [pane.editing] : []) : Search.rank(all, e => pane.score(e));
			// On a page, with nothing typed, what it has besides its settings.
			var pages = pane.mode === "browse" && pane.section !== "" && pane.q === "" ? pane.extraRows() : [];
			var links = pane.mode === "browse" && pane.section === "" && pane.q !== "" ? Search.rank(pane.actionLinks, l => Search.itemScore(l, pane.q)) : [];
			return links.concat(pages, shown.map(e => {
				var binding = pane.mode === "bind" && pane.editing?.id === e.id;
				var rv = Settings.rowValue(e);
				if (binding)
					rv = Object.assign({}, rv, { display: "Press key…", changed: true });
				return {
					label: e.label,
					subtitle: pane.section === "" && pane.mode === "browse" ? e.group : "",
					desc: pane.mode === "browse" || binding ? Settings.describe(e) : "",
					alwaysDesc: pane.mode === "browse" || binding,
					heading: pane.q !== "" || (pane.mode !== "browse" && pane.mode !== "bind") ? "" : pane.section === "changed" ? e.group : e.sub,
					icon: e.appIcon ?? "",
					lineIcon: e.icon,
					armId: e.id,
					entry: e,
					setting: rv,
					run: () => {
						pane.enter(e);
						return false;
					}
				};
			}));
		}

		emptyText: !Settings.loaded ? "Loading settings…" : pane.section === "changed" && pane.q === "" ? "Nothing changed" : "Nothing matches"
		emptyIcon: !Settings.loaded ? "" : pane.section === "changed" && pane.q === "" ? "check" : "search"
	}
}
