pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Persistent shell preferences (prefs.json), special workspaces (apps.json),
// launcher usage ranking (usage.json), and hidden desktop entries (X-Shell-Hidden).
Singleton {
	id: root

	readonly property string configDir: Quickshell.env("XDG_CONFIG_HOME") || Quickshell.env("HOME") + "/.config"
	readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/quickshell"
	readonly property string appsDataDir: (Quickshell.env("XDG_DATA_HOME") || Quickshell.env("HOME") + "/.local/share") + "/applications"

	// --- User preferences (prefs.json) ---------------------------------------
	readonly property var values: adapter
	readonly property var defaults: ({
		batteryIcon: true,
		batteryPercent: false,
		weather: true,
		clockSeconds: false,
		clockWeekday: true,
		weatherCity: "",
		focusWallpaper: true,
		focusDim: true
	})

	function set(key: string, value: var): void {
		adapter[key] = value;
		prefsFile.writeAdapter();
	}

	function reset(key: string): void {
		set(key, defaults[key]);
	}

	function resetAll(): void {
		for (const k of Object.keys(defaults))
			adapter[k] = defaults[k];
		prefsFile.writeAdapter();
	}

	function changed(key: string): bool {
		return adapter[key] !== defaults[key];
	}

	FileView {
		id: prefsFile
		path: root.configDir + "/quickshell/prefs.json"
		blockLoading: true
		printErrors: false

		JsonAdapter {
			id: adapter
			property bool batteryIcon: root.defaults.batteryIcon
			property bool batteryPercent: root.defaults.batteryPercent
			property bool weather: root.defaults.weather
			property bool clockSeconds: root.defaults.clockSeconds
			property bool clockWeekday: root.defaults.clockWeekday
			property string weatherCity: root.defaults.weatherCity
			property bool focusWallpaper: root.defaults.focusWallpaper
			property bool focusDim: root.defaults.focusDim
		}
	}

	// --- Special workspaces (apps.json from apply-apps) ----------------------
	readonly property var specials: {
		try {
			return JSON.parse(specialsFile.text()).specials ?? [];
		} catch (e) {
			return [];
		}
	}

	function findSpecial(name: string): var {
		return specials.find(s => s.name === name) ?? null;
	}

	function specialByDesktop(id: string): var {
		return specials.find(s => s.desktop !== undefined && s.desktop === id) ?? null;
	}

	FileView {
		id: specialsFile
		path: root.configDir + "/apps/apps.json"
		blockLoading: true
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
	}

	// --- Launcher frequency/recency ranking (usage.json) ---------------------
	property var uses: ({})

	function noteUsage(key: string): void {
		if (!key)
			return;
		var next = Object.assign({}, root.uses);
		next[key] = { n: (next[key]?.n ?? 0) + 1, last: Date.now() };
		root.uses = next;
		usageSave.restart();
	}

	function usageScore(key: string): real {
		var u = key ? root.uses[key] : null;
		if (!u)
			return 0;
		var days = (Date.now() - u.last) / 86400000;
		return u.n * (days < 1 ? 4 : days < 7 ? 2 : days < 30 ? 1 : 0.5);
	}

	Timer {
		id: usageSave
		interval: 1000
		onTriggered: usageFile.setText(JSON.stringify(root.uses))
	}

	FileView {
		id: usageFile
		path: root.stateDir + "/usage.json"
		blockLoading: true
		printErrors: false
		onLoaded: {
			try {
				root.uses = JSON.parse(text()) ?? {};
			} catch (e) {
				root.uses = {};
			}
		}
	}

	// --- Hidden desktop entries (X-Shell-Hidden in ~/.local/share/applications)
	property var hiddenApps: []
	readonly property var hiddenAppIds: hiddenApps.map(a => a.id)
	property var hideQueue: []
	property bool hiddenRefreshPending: false

	function hideApp(id: string): void {
		enqueueHide('mkdir -p "$1"; dest="$1/$2.desktop"; mark() { sed "/^NoDisplay=/d; /^\\[Desktop Entry\\]/a NoDisplay=true\\nX-Shell-Hidden=$1"; }; '
			+ 'if [ -f "$dest" ]; then grep -q "^X-Shell-Hidden=" "$dest" || { mark added < "$dest" > "$dest.new" && mv "$dest.new" "$dest"; }; exit; fi; '
			+ 'IFS=:; for d in ${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do [ -f "$d/applications/$2.desktop" ] && { mark copy < "$d/applications/$2.desktop" > "$dest"; exit; }; done; exit 1', id);
	}

	function unhideApp(id: string): void {
		enqueueHide('f="$1/$2.desktop"; case "$(grep -m1 "^X-Shell-Hidden=" "$f")" in '
			+ 'X-Shell-Hidden=copy) rm -f "$f";; X-Shell-Hidden=added) sed -i "/^NoDisplay=true$/d; /^X-Shell-Hidden=/d" "$f";; esac', id);
	}

	function enqueueHide(script: string, id: string): void {
		hideQueue.push(["sh", "-c", script, "sh", root.appsDataDir, id]);
		pumpHide();
	}

	function pumpHide(): void {
		if (hideChanger.running || hideQueue.length === 0)
			return;
		hideChanger.command = hideQueue.shift();
		hideChanger.running = true;
	}

	function refreshHiddenApps(): void {
		if (hideLister.running)
			hiddenRefreshPending = true;
		else
			hideLister.running = true;
	}

	Component.onCompleted: refreshHiddenApps()

	Process {
		id: hideChanger
		onExited: {
			if (root.hideQueue.length > 0)
				Qt.callLater(root.pumpHide);
			else
				root.refreshHiddenApps();
		}
	}

	Process {
		id: hideLister
		command: ["sh", "-c", 'for f in "$1"/*.desktop; do grep -q "^X-Shell-Hidden=" "$f" 2>/dev/null || continue; '
			+ 'printf "%s\\t%s\\n" "$(basename "$f" .desktop)" "$(grep -m1 "^Name=" "$f" | cut -d= -f2-)"; done', "sh", root.appsDataDir]
		onExited: {
			if (root.hiddenRefreshPending) {
				root.hiddenRefreshPending = false;
				Qt.callLater(root.refreshHiddenApps);
			}
		}
		stdout: StdioCollector {
			onStreamFinished: root.hiddenApps = this.text.split("\n").filter(l => l.includes("\t")).map(l => {
				var [id, name] = l.split("\t");
				return { id: id, name: name || id };
			}).sort((a, b) => a.name.localeCompare(b.name))
		}
	}
}
