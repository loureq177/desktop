import "../.."
import "../../Search.js" as Search
import QtQuick

// Searchable cheatsheet of Hyprland binds and shell keys (SUPER + /).
LauncherPane {
	id: pane

	readonly property string q: query.trim()
	property string returnTo: ""

	view: list
	icon: "keyboard"
	placeholder: "Search shortcuts…"
	canGoBack: returnTo !== ""

	function openSection(section: string, origin): void {
		returnTo = section === "settings" ? "settings:keyboard" : "";
	}

	function back(): bool {
		if (returnTo === "")
			return false;
		var dest = returnTo;
		returnTo = "";
		Panels.open("launcher", dest);
		return true;
	}

	function opened(): void {
		returnTo = "";
		list.rewind();
	}

	function closed(): void {
		returnTo = "";
	}

	readonly property var actionIcons: ({
		"Essential: Browser": "globe", "Essential: Terminal": "terminal", "Essential: Launcher": "search",
		"Windows: Focus window": "app-window", "Windows: Move window": "move", "Windows: Resize window": "maximize-2",
		"Windows: Focus previous window": "rotate-ccw", "Windows: Switch to workspace": "layout-grid",
		"Windows: Move window to workspace": "move", "Windows: Close window": "x", "Windows: Kill window": "circle-x",
		"Windows: Toggle fullscreen": "maximize", "Windows: Toggle window split": "columns-2", "Windows: Toggle floating": "copy",
		"Terminal: Scroll": "terminal", "Capture: Screenshot of the screen": "monitor",
		"Notifications: Open latest notification": "message-square", "Notifications: Close latest notification": "x"
	})

	function keyIcon(e: var): string {
		if (e.category === "Mouse")
			return "mouse";
		if (e.category === "Gestures")
			return "hand";
		if (e.category === "In the launcher")
			return "eye-off";
		if (e.category === "Special workspaces")
			return Prefs.specials.find(sp => sp.title === e.action)?.icon || "app-window";
		return actionIcons[e.id] ?? Commands.all.find(c => c.bind === e.id)?.icon ?? "keyboard";
	}

	onQueryChanged: list.reset()

	ResultList {
		id: list
		anchors.fill: parent
		items: Search.rank(Keybinds.entries, e => Search.matchScore([[e.action, 0], [e.chord, 4], [e.category, 7]], pane.q)).map(e => ({
			label: e.action,
			subtitle: pane.q === "" ? "" : e.category,
			heading: pane.q === "" ? e.category : "",
			lineIcon: pane.keyIcon(e),
			chord: e.chord,
			run: () => false
		}))
		emptyText: Keybinds.loaded ? "Nothing matches" : "Loading shortcuts…"
		emptyIcon: Keybinds.loaded ? "search" : ""
	}
}
