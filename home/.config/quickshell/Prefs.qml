pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "widgets"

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
		barPosition: "top",
		barLauncher: true,
		barWorkspaces: true,
		barSpecials: true,
		barTray: true,
		barAudio: true,
		barBluetooth: true,
		quickActions: "network,bluetooth,nightlight,focus",
		screensaverEnabled: true,
		screensaverOnBattery: false,
		screensaverStyle: "topo",
		screensaverClock: true,
		batteryIcon: true,
		batteryPercent: false,
		weather: true,
		clockSeconds: false,
		clockDate: "full",
		weatherCity: "",
		focusWallpaper: true,
		focusDim: true,
		recordAudio: true,
		recordMic: false,
		recordCam: false,
		recordMode: "screen",
		recordCamX: 1000,
		recordCamY: 1000,
		recordCamW: 360,
		recordCamH: 202
	})

	function set(key: string, value: var): void {
		var patch = {};
		patch[key] = value;
		setMany(patch);
	}

	function setMany(patch: var): void {
		for (const key of Object.keys(patch)) {
			adapter[key] = patch[key];
			// Keep at least one battery indicator on the bar so it stays the Actions anchor.
			if (key === "batteryIcon" && !patch[key] && !adapter.batteryPercent)
				adapter.batteryPercent = true;
			else if (key === "batteryPercent" && !patch[key] && !adapter.batteryIcon)
				adapter.batteryIcon = true;
		}
		prefsFile.writeAdapter();
		if (Object.prototype.hasOwnProperty.call(patch, "barPosition"))
			Hypr.setBarPosition(adapter.barPosition);
	}

	function reset(key: string): void {
		set(key, defaults[key]);
	}

	function resetAll(): void {
		for (const k of Object.keys(defaults))
			adapter[k] = defaults[k];
		prefsFile.writeAdapter();
		Hypr.setBarPosition(adapter.barPosition);
	}

	function changed(key: string): bool {
		return adapter[key] !== defaults[key];
	}

	FileView {
		id: prefsFile
		path: root.configDir + "/quickshell/prefs.json"
		blockLoading: true
		printErrors: false
		onLoaded: root.ensureBatteryIndicator()

		JsonAdapter {
			id: adapter
			property string barPosition: root.defaults.barPosition
			property bool barLauncher: root.defaults.barLauncher
			property bool barWorkspaces: root.defaults.barWorkspaces
			property bool barSpecials: root.defaults.barSpecials
			property bool barTray: root.defaults.barTray
			property bool barAudio: root.defaults.barAudio
			property bool barBluetooth: root.defaults.barBluetooth
			property string quickActions: root.defaults.quickActions
			property bool screensaverEnabled: root.defaults.screensaverEnabled
			property bool screensaverOnBattery: root.defaults.screensaverOnBattery
			property string screensaverStyle: root.defaults.screensaverStyle
			property bool screensaverClock: root.defaults.screensaverClock
			property bool batteryIcon: root.defaults.batteryIcon
			property bool batteryPercent: root.defaults.batteryPercent
			property bool weather: root.defaults.weather
			property bool clockSeconds: root.defaults.clockSeconds
			property string clockDate: root.defaults.clockDate
			property string weatherCity: root.defaults.weatherCity
			property bool focusWallpaper: root.defaults.focusWallpaper
			property bool focusDim: root.defaults.focusDim
			property bool recordAudio: root.defaults.recordAudio
			property bool recordMic: root.defaults.recordMic
			property bool recordCam: root.defaults.recordCam
			property string recordMode: root.defaults.recordMode
			property int recordCamX: root.defaults.recordCamX
			property int recordCamY: root.defaults.recordCamY
			property int recordCamW: root.defaults.recordCamW
			property int recordCamH: root.defaults.recordCamH
		}
	}

	function ensureBatteryIndicator(): void {
		if (!adapter.batteryIcon && !adapter.batteryPercent) {
			adapter.batteryIcon = true;
			prefsFile.writeAdapter();
		}
	}

	readonly property var quickActionIds: {
		var ids = String(adapter.quickActions || "").split(",").map(s => s.trim()).filter(s => s !== "");
		return ids.length > 0 ? ids : root.defaults.quickActions.split(",");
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
		hideChanger.run(["sh", "-c", script, "sh", root.appsDataDir, id]);
	}

	function refreshHiddenApps(): void {
		hideLister.run();
	}

	Component.onCompleted: refreshHiddenApps()

	CommandRunner {
		id: hideChanger
		mode: "queue"
		onSettled: root.refreshHiddenApps()
	}

	CommandRunner {
		id: hideLister
		command: ["sh", "-c", 'for f in "$1"/*.desktop; do grep -q "^X-Shell-Hidden=" "$f" 2>/dev/null || continue; '
			+ 'printf "%s\\t%s\\n" "$(basename "$f" .desktop)" "$(grep -m1 "^Name=" "$f" | cut -d= -f2-)"; done', "sh", root.appsDataDir]
		onFinished: (code, out) => {
			root.hiddenApps = out.split("\n").filter(l => l.includes("\t")).map(l => {
				var [id, name] = l.split("\t");
				return { id: id, name: name || id };
			}).sort((a, b) => a.name.localeCompare(b.name));
		}
	}
}
