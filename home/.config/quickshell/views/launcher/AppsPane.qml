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
	// Whole rows of tiles, as many as the launcher has room for: none cut at the bottom.
	preferredHeight: q === "" ? Math.min(list.preferredHeight, tileRoom.headings * list.headingHeight + tileRoom.rows * list.tileHeight) : list.preferredHeight
	// What a command picked still needs typed ("/timer "): its hint after the text.
	hint: {
		var typed = pane.q.toLowerCase().replace(/^\//, "");
		var c = Commands.all.find(c => c.query && c.query.trim().replace(/^\//, "") === typed);
		return c?.hint ?? "";
	}

	QtObject {
		id: tileRoom
		readonly property int headings: pane.rows.some(r => r.heading === "frequent") ? 2 : 0
		readonly property int space: Theme.listHeight - headings * list.headingHeight
		// A name's second line takes the tile's padding, not a row.
		readonly property int rows: Math.max(1, Math.round(space / (list.tileContent + 20)))
	}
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
		if (!row?.entry || !removal.ask(row.armId, false))
			return;
		Prefs.hideApp(row.entry.id);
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
	readonly property var apps: (DesktopEntries.applications.values ?? []).filter(e => !Prefs.specialByDesktop(e.id) && !Prefs.hiddenAppIds.includes(e.id)).map(e => {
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
	}).concat(Prefs.specials.map(sp => ({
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
		desc: c.desc ?? "",
		argument: c.argument ?? "",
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
		lineIcon: p.icon,
		page: true,
		pageKey: p.key,
		chevron: true,
		heading: "settings",
		desc: p.desc ?? "",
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
			desc: e.desc ?? "",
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

	// Home file & folder search via `fd`, debounced while typing.
	QtObject {
		id: files

		readonly property int limit: pane.allFiles ? 100000 : 6
		readonly property string query: !pane.commandsOnly && pane.q.length >= 2 && Search.calculate(pane.q) === null ? pane.q : ""
		readonly property string home: Quickshell.env("HOME")
		readonly property var skipped: [".git", ".cache", "Cache", "Code Cache", ".venv", "node_modules", "__pycache__", ".ruff_cache", ".pytest_cache", ".local/bin", ".local/share", ".local/lib", ".local/state", ".var", ".triton", ".sklauncher", ".claude", ".gemini", ".opencode", ".config/mozilla", ".config/chromium",
			"*.aux", "*.bbl", "*.bcf", "*.blg", "*.fdb_latexmk", "*.fls", "*.lof", "*.lot", "*.toc", "*.out", "*.run.xml", "*.synctex.gz", "*.pyc", "*.o"]
		readonly property var words: query.trim().toLowerCase().split(/\s+/).filter(w => w !== "")
		property var paths: []
		property string found: ""
		property bool failed: false
		property bool killed: false
		readonly property bool searching: wanted !== "" && found !== wanted && !failed
		readonly property string wanted: words.reduce((a, w) => w.length > a.length ? w : a, "")

		function iconFor(name: string, folder: bool): string {
			if (folder)
				return "folder";
			var ext = name.includes(".") ? name.split(".").pop().toLowerCase() : "";
			if (ext === "pdf")
				return "application-pdf";
			if (["png", "jpg", "jpeg", "webp", "gif", "svg", "bmp", "heic"].includes(ext))
				return "image-x-generic";
			if (["mp4", "mkv", "webm", "mov", "avi"].includes(ext))
				return "video-x-generic";
			if (["mp3", "flac", "ogg", "opus", "wav", "m4a"].includes(ext))
				return "audio-x-generic";
			if (["zip", "tar", "gz", "xz", "zst", "7z", "rar"].includes(ext))
				return "package-x-generic";
			return "text-x-generic";
		}

		onWantedChanged: {
			if (wanted !== "") {
				searchSoon.restart();
				return;
			}
			searchSoon.stop();
			files.killed = fd.running;
			fd.running = false;
			paths = [];
			found = "";
			failed = false;
		}

		property Timer searchSoon: Timer {
			interval: 60
			onTriggered: {
				if (fdProc.running) {
					files.killed = true;
					fdProc.running = false;
				} else {
					fdProc.search();
				}
			}
		}

		property Process fd: Process {
			id: fdProc
			property string word: ""

			function search(): void {
				word = files.wanted;
				files.killed = false;
				if (word === "") {
					files.paths = [];
					files.found = "";
					files.failed = false;
					return;
				}
				var cmd = ["fd", "--hidden", "--no-ignore-vcs", "--one-file-system", "--full-path", "--fixed-strings", "--ignore-case", "--max-results", "1000"];
				for (var d of files.skipped)
					cmd.push("--exclude", d);
				command = cmd.concat(["--", word, files.home]);
				running = true;
			}

			onExited: code => {
				files.failed = !files.killed && code !== 0 && code !== 1 && word === files.wanted;
				if (word !== files.wanted)
					search();
			}

			stdout: StdioCollector {
				onStreamFinished: {
					if (fdProc.word !== files.wanted)
						return;
					var prefix = files.home + "/";
					files.paths = this.text.split("\n").filter(l => l !== "").map(p => {
						var folder = p.endsWith("/");
						var full = folder ? p.slice(0, -1) : p;
						var rel = full.startsWith(prefix) ? full.slice(prefix.length) : full;
						var parts = rel.split("/");
						var hidden = parts.slice(0, -1).some(x => x.startsWith("."));
						return { full: full, rel: rel, low: rel.toLowerCase(), name: parts[parts.length - 1], depth: parts.length, folder: folder, hidden: hidden };
					});
					files.found = fdProc.word;
				}
			}
		}

		readonly property var matches: {
			if (words.length === 0)
				return [];
			var scored = [];
			for (var p of paths) {
				if (!words.every(w => p.low.includes(w)))
					continue;
				var best = 3;
				for (var w of words) {
					var s = Search.fieldScore(p.name, w);
					if (s !== -1)
						best = Math.min(best, s);
				}
				scored.push(Object.assign({ score: best }, p));
			}
			scored.sort((a, b) => a.hidden - b.hidden || a.score - b.score || a.depth - b.depth || a.name.length - b.name.length || (a.rel < b.rel ? -1 : a.rel > b.rel ? 1 : 0));
			return scored;
		}

		readonly property var items: matches.slice(0, limit).map(f => ({
			label: f.name,
			subtitle: f.rel.includes("/") ? "~/" + f.rel.slice(0, f.rel.length - f.name.length - 1) : "~",
			icon: files.iconFor(f.name, f.folder),
			heading: "files",
			path: f.full,
			run: () => Hypr.exec(["xdg-open", f.full])
		}))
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
		armedText: "Delete again to hide"
		tileHeight: Math.floor(tileRoom.space / tileRoom.rows)
		tileLines: 2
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
		// With nothing typed, all of them as a grid: a row of the most used, then the rest by name.
		if (pane.q === "") {
			var tile = it => Object.assign({}, it, { subtitle: "" });  // a tile has room for the name only
			var frequent = pane.apps.filter(it => Prefs.usageScore(it.usage) > 0)
				.sort((a, b) => Prefs.usageScore(b.usage) - Prefs.usageScore(a.usage) || byName(a, b)).slice(0, list.tilesPerRow).map(tile);
			var rest = pane.apps.filter(it => !frequent.some(f => f.usage === it.usage)).sort(byName).map(tile);
			var tileRows = (heading, all) => Array.from({ length: Math.ceil(all.length / list.tilesPerRow) },
				(_, i) => ({ label: "", heading: heading, tiles: all.slice(i * list.tilesPerRow, (i + 1) * list.tilesPerRow) }));
			return tileRows("frequent", frequent).concat(tileRows(frequent.length > 0 ? "all apps" : "", rest));
		}
		// Apps, commands and settings each under its heading, the group with the best match
		// first; in each the best match first, then the more used. Files last.
		// A setting page matched only by a keyword yields when one of its own settings matched directly.
		var ql = pane.q.toLowerCase();
		var directSections = new Set(pane.settingRows.filter(r => Search.fieldScore(r.label, ql) !== -1).map(r => r.setting.section));
		var pages = pane.settingPages.filter(p => Search.fieldScore(p.label, ql) !== -1 || !directSections.has(p.pageKey));
		var byUse = (a, b) => Prefs.usageScore(b.usage) - Prefs.usageScore(a.usage) || byName(a, b);
		var appScore = it => it.entry ? Search.appScore(it.entry, pane.q) : Search.itemScore(it, pane.q);
		var pageScore = it => Search.matchScore([[it.label, 0], [it.keywords, 6]], pane.q);
		var apps = Search.rank(pane.apps, appScore, byUse);
		var commands = Search.rank(pane.commands, it => Search.itemScore(it, pane.q), byUse);
		var settingPages = Search.rank(pages, pageScore);
		var groups = [
			{ heading: "apps", rows: apps, score: apps.length ? appScore(apps[0]) : -1 },
			{ heading: "commands", rows: commands, score: commands.length ? Search.itemScore(commands[0], pane.q) : -1 },
			{ heading: "settings", rows: settingPages.concat(pane.settingRows), score: Math.min(settingPages.length ? pageScore(settingPages[0]) : 99,
				pane.settingRows.length ? Search.settingScore(pane.settingRows[0].setting, pane.q, false) : 99) }
		].map((g, order) => Object.assign(g, { order: order })).filter(g => g.rows.length > 0);
		groups.sort((a, b) => a.score - b.score || a.order - b.order);
		var titled = groups.length > 1 || files.items.length > 0;
		var matches = [].concat(...groups.map(g => g.rows.map(r => Object.assign({}, r, { heading: titled ? g.heading : "" }))));
		return timer.concat(calc === null ? [] : [{
			label: "= " + calc,
			lineIcon: "calculator",
			accent: true,
			run: () => Quickshell.execDetached(["wl-copy", calc])
		}]).concat(matches, files.items, files.matches.length > files.items.length ? [{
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
