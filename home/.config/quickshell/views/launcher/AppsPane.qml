import "../.."
import "../../widgets"
import "../../Search.js" as Search
import Quickshell
import Quickshell.Io
import QtQuick

// The apps, specials and commands by name, then settings and files; arithmetic. "/" lists only
// the commands. With nothing typed, the most used apps come first; ties go to the more used.
LauncherPane {
	id: pane

	readonly property string q: query.trim()
	readonly property bool commandsOnly: q.startsWith("/")
	// Where a setting found here is edited.
	property var settingsPane: null

	icon: commandsOnly ? "zap" : q.startsWith("=") ? "calculator" : "search"
	placeholder: "Search…"
	preferredHeight: list.preferredHeight
	footer: list.currentTip
	// The most used apps' tiles, picked: Left and Right go among them.
	grid: q === "" && list.items[list.currentIndex]?.tiles !== undefined

	function step(delta: int, repeat: bool): void {
		applyRows();
		list.step(delta, repeat);
	}

	function stepColumn(delta: int, repeat: bool): void {
		list.stepTile(delta);
	}

	function activate(): void {
		applyRows();
		list.activate();
	}

	// Delete twice: the app picked leaves the launcher (Settings › Desktop brings it back).
	function removeValue(): void {
		var row = list.picked();
		if (!row?.entry || !removal.ask(row.armId))
			return;
		HiddenApps.hide(row.entry.id);
	}

	Confirm {
		id: removal
	}

	// Today, for the calendar's icon: set as the launcher opens.
	property int day: new Date().getDate()

	function opened(): void {
		day = new Date().getDate();
		allFiles = false;
		list.rewind();
	}

	// The icon with today's date in its <text id="day">.
	function dated(icon: string): string {
		if (icon !== "icons/google-calendar.svg" || calendarIcon.text() === "")
			return icon;
		return "data:image/svg+xml;utf8," + encodeURIComponent(calendarIcon.text().replace(/(id="day"[^>]*>)\d+</, "$1" + day + "<"));
	}

	FileView {
		id: calendarIcon
		path: Quickshell.shellDir + "/icons/google-calendar.svg"
		blockLoading: true
		printErrors: false
	}

	// Desktop entries a special workspace stands for are listed as that special
	// instead, which opens the app where it lives.
	// Hidden ones too, at once: Quickshell reads a changed entry only as it starts.
	readonly property var apps: (DesktopEntries.applications.values ?? []).filter(e => !Specials.byDesktopEntry(e.id) && !HiddenApps.ids.includes(e.id)).map(e => {
		var label = e.name || e.id;
		return {
			label: label,
			// What it is when the name does not say (Amberol: Music Player); no comment sentences.
			subtitle: e.genericName && e.genericName !== label ? e.genericName : "",
			icon: e.icon,
			entry: e,
			usage: "app:" + e.id,
			armId: "app:" + e.id,
			run: () => Hypr.exec(Commands.entryCommand(e), e.workingDirectory)
		};
	}).concat(Specials.list.map(sp => ({
		label: sp.app,
		subtitle: sp.app !== sp.title ? sp.title : "",
		icon: sp.appIcon.startsWith("icons/") ? pane.dated(sp.appIcon) : (sp.desktop ? DesktopEntries.byId(sp.desktop)?.icon : "") || sp.appIcon,
		lineIcon: sp.icon,
		usage: "special:" + sp.name,
		keywords: [sp.name, sp.title, sp.keywords].join(" "),
		run: () => Hypr.toggleSpecial(sp.name)
	})))

	// Not per key: the headings come in rows, for "/" alone.
	readonly property var commands: Commands.all.map(c => ({
		label: Commands.label(c),
		lineIcon: c.icon,
		group: c.group,
		usage: "cmd:" + c.id,
		tooltip: c.desc ?? "",
		keywords: [c.desc, c.keywords].filter(k => k).join(" "),
		confirm: c.confirm,
		chord: c.bind ? Keybinds.chordFor(c.bind) : "",
		run: c.query ? () => {
			pane.queryRequested(c.query);
			return false;
		} : c.run
	}))

	// "timer 25", "/timer 1h 30", "timer 90s": seconds, or 0. A number with no unit is minutes.
	function timerSeconds(): int {
		var m = /^\/?timer\s+(.+)$/i.exec(q);
		var spec = m ? m[1].toLowerCase().replace(/\s+/g, "") : "";
		if (/\d$/.test(spec))
			spec += "m";
		if (!/^(\d+(h|min|m|s))+$/.test(spec))
			return 0;
		var secs = 0, unit = { h: 3600, min: 60, m: 60, s: 1 }, re = /(\d+)(h|min|m|s)/g, part;
		while ((part = re.exec(spec)) !== null)
			secs += parseInt(part[1]) * unit[part[2]];
		return secs;
	}

	function spoken(secs: int): string {
		var h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s = secs % 60;
		return [h ? h + " h" : "", m ? m + " min" : "", s ? s + " s" : ""].filter(x => x).join(" ");
	}

	// The settings' pages, ranked with the apps: "appearance" finds the page, but a direct
	// setting match (like "wallpaper") is not buried behind a keyword-only page match.
	readonly property var settingPages: q.length < 2 || commandsOnly || !settingsPane ? [] : Settings.pages.map(p => ({
		label: p.label,
		subtitle: "Settings",
		lineIcon: p.icon,
		page: true,
		pageKey: p.key,
		chevron: true,
		tooltip: p.desc ?? "",
		keywords: p.keywords ?? "",
		run: () => {
			Panels.open("launcher", "settings");
			pane.settingsPane.openSection(p.key);
			return false;
		}
	}))

	// A bool flips here; the rest opens in the settings, Esc back to their list.
	readonly property var settingRows: {
		if (q.length < 2 || commandsOnly || !settingsPane)
			return [];
		// Advanced's raw options only in the settings' own search: they are Hyprland's words.
		return Search.rank(Settings.entries.filter(e => e.section !== "advanced"), e => Search.settingScore(e, q, false)).slice(0, 4).map(e => ({
			label: e.label,
			subtitle: e.group,
			lineIcon: e.icon,
			heading: "settings",
			setting: e,
			run: () => {
				if (e.kind === "bool") {
					Settings.set(e, !e.value);
					return false;
				}
				Panels.open("launcher", "settings");
				pane.settingsPane.edit(e);
				return false;
			}
		}));
	}

	// Six files, every one after "Show all" while the search goes on.
	property bool allFiles: false

	FileSearch {
		id: files
		limit: pane.allFiles ? 100000 : 6
		query: !pane.commandsOnly && pane.q.length >= 2 && Search.calculate(pane.q) === null ? pane.q : ""
	}

	// A key changes the rows up to four times (query, settings, files): the list is made
	// once, after them. Files come in after the keypress: the row picked stays.
	property bool rowsStale: false
	onRowsChanged: {
		rowsStale = true;
		Qt.callLater(applyRows);
	}

	function applyRows(): void {
		if (!rowsStale)
			return;
		rowsStale = false;
		var index = list.currentIndex;
		list.items = rows;
		list.currentIndex = Math.max(0, Math.min(index, list.count - 1));
	}
	Component.onCompleted: list.items = rows
	onQueryChanged: {
		removal.reset();
		if (files.query === "")
			allFiles = false;
		list.reset();
	}

	ResultList {
		id: list
		anchors.fill: parent
		emptyText: files.searching ? "" : "Nothing matches"
		armedId: removal.armed
		armedText: "Delete again to hide it from the launcher"
	}

	readonly property var rows: {
		var secs = pane.timerSeconds();
		var timer = secs > 0 ? [{
			label: "Timer " + pane.spoken(secs),
			subtitle: Modes.timerLeft > 0 ? "Replaces the " + Modes.timerText(Modes.timerLeft) + " left" : "",
			lineIcon: "timer",
			accent: true,
			run: () => Commands.script("timer " + secs + "s")
		}] : [];
		if (pane.q === "/")
			return pane.commands.map(c => Object.assign({ heading: c.group }, c));
		if (pane.commandsOnly)
			return timer.concat(Search.rank(pane.commands, it => Search.itemScore(it, pane.q.substring(1).trim())));
		var calc = Search.calculate(pane.q);
		var byName = (a, b) => a.label.localeCompare(b.label);
		if (pane.q === "") {
			var frequent = pane.apps.filter(it => Usage.score(it.usage) > 0)
				.sort((a, b) => Usage.score(b.usage) - Usage.score(a.usage) || byName(a, b)).slice(0, list.tilesPerRow)
				.map(it => Object.assign({}, it, { subtitle: "" }));  // a tile has room for the name only
			var heading = h => it => frequent.length > 0 ? Object.assign({ heading: h }, it) : it;
			return (frequent.length > 0 ? [{ label: "", heading: "frequent", tiles: frequent }] : [])
				.concat(pane.apps.filter(it => !frequent.some(f => f.usage === it.usage)).sort(byName).map(heading("all apps")));
		}
		// The apps, the specials and the commands, best match first, then the more used.
		// A setting page matched only by a keyword yields when one of its own settings matched directly.
		var ql = pane.q.toLowerCase();
		var directSections = new Set(pane.settingRows.filter(r => Search.fieldScore(r.label, ql) !== -1).map(r => r.setting.section));
		var pages = pane.settingPages.filter(p => Search.fieldScore(p.label, ql) !== -1 || !directSections.has(p.pageKey));
		var matches = Search.rank(pane.apps.concat(pane.commands, pages),
			it => it.entry ? Search.appScore(it.entry, pane.q) : it.page ? Search.matchScore([[it.label, 0], [it.keywords, 6]], pane.q) : Search.itemScore(it, pane.q),
			(a, b) => Usage.score(b.usage) - Usage.score(a.usage) || byName(a, b));
		return timer.concat(calc === null ? [] : [{
			label: "= " + calc,
			lineIcon: "calculator",
			accent: true,
			run: () => Quickshell.execDetached(["wl-copy", calc])
		}]).concat(matches, pane.settingRows, files.items, files.matches.length > files.items.length ? [{
			label: "Show all " + files.matches.length + " files",
			lineIcon: "folder",
			heading: "files",
			run: () => {
				pane.allFiles = true;
				return false;
			}
		}] : []);
	}
}
