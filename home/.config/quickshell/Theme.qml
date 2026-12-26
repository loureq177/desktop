pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "widgets"

// Colours and shared sizes come from ~/.config/ui/ui.toml (via ui.json, followed as apply-ui
// writes it: no restart); the rest is the shell's own.
Singleton {
	id: theme

	// Keep a minimal valid snapshot so a missing/empty/partial ui.json never breaks Theme bindings.
	readonly property var fallbackUi: ({
		rounding: { window: 12, power: 2.0 },
		border: { size: 2 },
		spacing: { gaps_in: 6, gaps_out: 12, fill_single: false },
		opacity: { active: 1.0, inactive: 1.0, dim_special: 0.55 },
		animation: { duration: 360 },
		font: { family: "sans-serif", mono: "monospace", size: 16 },
		theme: { name: "" },
		colors: {
			bg_main: "#0d1117", bg_card: "#161b22", bg_hover: "#21262d", border: "#30363d",
			accent_blue: "#58a6ff", accent_purple: "#bc8cff", accent_green: "#3fb950",
			warning: "#d29922", critical: "#f85149",
			text_main: "#c9d1d9", text_dim: "#8b949e", text_muted: "#484f58",
			shadow: "#010409", bg_deep: "#010409"
		},
		derived: {}
	})
	property var lastUi: fallbackUi
	readonly property var ui: {
		try {
			var parsed = JSON.parse(uiFile.text());
			return parsed && typeof parsed === "object" && parsed.colors ? parsed : theme.lastUi;
		} catch (e) {
			return theme.lastUi;
		}
	}
	onUiChanged: {
		if (!ui)
			return;
		lastUi = ui;
		if (committedTheme !== "" && ui.theme?.name === committedTheme) {
			committedTheme = "";
			previewColors = null;
		}
		if (committedAccentKey !== "" && ui.colors?.[committedAccentKey] === committedAccentValue) {
			committedAccentKey = "";
			committedAccentValue = "";
			previewColors = null;
		}
	}

	FileView {
		id: uiFile
		path: Quickshell.shellDir + "/ui.json"
		blockLoading: true
		watchChanges: true
		onFileChanged: reload()
	}

	// Live preview while browsing Themes or Wallpapers in LookView: shell + wallpaper update
	// in memory immediately, while apply-ui --preview syncs Hyprland borders, Ghostty and Neovim.
	property var previewColors: null
	property string previewWallpaperPath: ""
	property string committedTheme: ""
	property string committedWallpaper: ""
	property string committedAccentKey: ""
	property string committedAccentValue: ""
	property bool desktopPreviewActive: false
	// Normalized 0..1 origin for the radial wallpaper reveal shader.
	property point wallpaperRevealOrigin: Qt.point(0.5, 0.5)
	readonly property var activeColors: previewColors ?? ui?.colors ?? fallbackUi.colors

	CommandRunner {
		id: desktopPreview
		mode: "latest"
	}

	function setPreview(colors: var, wallPath: string, themeName: string): void {
		committedTheme = "";
		committedWallpaper = "";
		committedAccentKey = "";
		committedAccentValue = "";
		previewColors = colors ?? null;
		previewWallpaperPath = wallPath ?? "";
		if (themeName && themeName !== "") {
			desktopPreviewActive = true;
			desktopPreview.run([Commands.libexec + "apply-ui", "--preview=" + themeName]);
		}
	}

	function setAccentPreview(colorKey: string, hexColor: string): void {
		committedTheme = "";
		committedAccentKey = "";
		committedAccentValue = "";
		var next = Object.assign({}, ui.colors);
		next[colorKey] = hexColor;
		previewColors = next;
		var ab = String(next.accent_blue ?? "").replace(/^#/, "");
		var ap = String(next.accent_purple ?? "").replace(/^#/, "");
		if (ab.length === 6 && ap.length === 6) {
			desktopPreviewActive = true;
			desktopPreview.run(["hyprctl", "eval",
				"hl.config({ general = { col = { active_border = { colors = { 'rgba(" + ab + "ee)', 'rgba(" + ap + "ee)' }, angle = 45 } } } })"]);
		}
	}

	function commitAccentPreview(colorKey: string, hexColor: string): void {
		committedAccentKey = colorKey;
		committedAccentValue = hexColor;
		desktopPreviewActive = false;
		desktopPreview.cancel();
		if (ui.colors?.[colorKey] === hexColor) {
			committedAccentKey = "";
			committedAccentValue = "";
			previewColors = null;
		}
	}

	function commitPreview(themeName: string, wallPath: string): void {
		committedTheme = themeName;
		committedWallpaper = wallPath;
		desktopPreviewActive = false;
		desktopPreview.cancel();
		if (themeName !== "" && ui.theme?.name === themeName) {
			committedTheme = "";
			previewColors = null;
		}
		if (wallPath !== "" && wallpaperPath === wallPath) {
			committedWallpaper = "";
			previewWallpaperPath = "";
		}
	}

	function clearPreview(): void {
		if (committedTheme === "" && committedAccentKey === "") {
			previewColors = null;
			if (desktopPreviewActive) {
				desktopPreviewActive = false;
				desktopPreview.run([Commands.libexec + "apply-ui", "--preview-restore"]);
			}
		}
		if (committedWallpaper === "")
			previewWallpaperPath = "";
	}

	readonly property string bgMain: activeColors.bg_main
	readonly property string bgCard: activeColors.bg_card
	readonly property string bgHover: activeColors.bg_hover
	readonly property string border: activeColors.border
	readonly property string accentBlue: activeColors.accent_blue
	readonly property string accentPurple: activeColors.accent_purple
	readonly property string accentGreen: activeColors.accent_green
	readonly property string warning: activeColors.warning
	readonly property string critical: activeColors.critical
	readonly property string textMain: activeColors.text_main
	readonly property string textDim: activeColors.text_dim
	readonly property string textMuted: activeColors.text_muted
	readonly property string shadow: activeColors.shadow
	readonly property string bgDeep: activeColors.bg_deep ?? activeColors.shadow

	readonly property color scrimColor: "#000000"
	readonly property color backdropColor: alpha(scrimColor, ui.opacity?.dim_special ?? 0.55)

	readonly property int borderSize: ui.border?.size ?? 2
	// The tiles' hairlines go with the windows' border.
	readonly property int hairline: borderSize > 0 ? 1 : 0
	readonly property int roundingWindow: ui.rounding?.window ?? 12
	// The corner a window shows: Hyprland grows the radius by power / 2, the border adds its own.
	readonly property real roundingShown: roundingWindow > 0 ? roundingWindow * (ui.rounding?.power ?? 2) / 2 + borderSize : 0
	// Derived by apply-ui from rounding.window (two thirds, then 0.6 of that).
	readonly property int roundingElement: ui.derived?.rounding_element ?? Math.max(6, Math.round(roundingWindow * 2 / 3))
	readonly property int roundingSubtle: ui.derived?.rounding_subtle ?? Math.max(3, Math.round(roundingElement * 0.6))
	readonly property int paddingCard: 16
	// Buttons: in a header or a form, and inside a row.
	readonly property int controlHeight: Math.max(28, fontSize + 14)
	readonly property int controlHeightSmall: Math.max(22, fontSize + 8)
	// A row of a drawer's lists (Wi-Fi, Bluetooth, Focus).
	readonly property int rowHeightDrawer: Math.max(44, fontSize * 2 + 16)
	// The launcher; its lists stop growing at whole rows, never a few pixels short of one.
	readonly property int windowWidth: 960
	readonly property int rowHeight: Math.max(48, fontSize * 2 + 24)
	readonly property int listHeight: Math.floor(616 / rowHeight) * rowHeight
	// The icon at the start of a launcher row.
	readonly property int rowIcon: 32

	readonly property string fontFamily: ui.font?.family ?? "sans-serif"
	readonly property string fontMono: ui.font?.mono ?? "monospace"
	// Pixels, like every font size in the shell. Only the big numbers and
	// glyphs (clock, temperature, emoji) have sizes of their own.
	readonly property int fontSize: Math.max(10, Math.min(22, ui.font?.size ?? 16))
	readonly property int fontSizeTiny: Math.max(10, fontSize - 4)
	readonly property int fontSizeSmall: Math.max(11, fontSize - 2)
	readonly property int fontSizeBar: Math.max(12, fontSize - 1)
	// Titles and the search field.
	readonly property int fontSizeLarge: fontSize + 2

	// Effective outer window gap (0 when spacing.edge_gaps is disabled).
	readonly property int gapsOut: ui.derived?.gaps_out ?? ui.spacing?.gaps_out ?? 12
	// Bar geometry: shared with Hyprland (look.lua) via apply-ui.
	readonly property int barHeight: ui.derived?.bar_height ?? 30
	// Tracks outer window gaps, keeping a tight 6 px margin when windows sit flush to the edges.
	readonly property int barMarginX: Math.max(6, gapsOut)
	readonly property int barMarginY: ui.derived?.bar_margin_y ?? 2
	// How much of the windows' outer gap the bar gives back on its side.
	readonly property int barGapTrim: ui.derived?.bar_gap_trim ?? 2

	// The drawers, the toasts and the OSD: below the bar, the drawers and the
	// toasts at its right end.
	readonly property int drawerWidth: 500
	// Matches a NotificationCenter card's width inside the drawer so text wraps identically.
	readonly property int toastWidth: drawerWidth - paddingCard * 2
	// Tracks outer window gaps, keeping 10 px breathing room when windows sit flush.
	readonly property int panelMargin: Math.max(10, gapsOut)
	readonly property int panelTop: barMarginY * 2 + barHeight + panelMargin
	// One tiled window alone fills the screen below the bar (look.lua).
	readonly property bool fillSingle: ui.spacing?.fill_single ?? false
	// Inside a notification card.
	readonly property int notifPadV: 14
	readonly property int notifPadH: 16

	function alpha(c, a) {
		var q = Qt.color(c);
		return Qt.rgba(q.r, q.g, q.b, a);
	}
	// The keyboard's place in a list or among tiles: grey, so that it never
	// reads as a switch that is on or as an accent.
	readonly property color selectionBg: alpha(textMain, hairline > 0 ? 0.06 : 0.08)
	readonly property color selectionBorder: alpha(textMain, 0.12)
	// A button under the pointer: a tint, so the glass stays glass.
	readonly property color hoverBg: alpha(textMain, 0.06)
	// A raised neutral fill: keycaps, an off badge.
	readonly property color raisedBg: alpha(textMain, 0.10)
	// The empty part of a level or a slider.
	readonly property color track: alpha(textMain, 0.16)

	// What is on or chosen, in its colour (the accent unless said): one fill and one edge.
	function tint(c) {
		return alpha(c ?? accentBlue, 0.16);
	}
	function tintBorder(c) {
		return alpha(c ?? accentBlue, 0.3);
	}
	function tintHover(c) {
		return alpha(c ?? accentBlue, 0.24);
	}
	// Past the text, away from the background: what lights up, a QR code's light.
	readonly property color textStrong: Qt.lighter(textMain, 1.3)
	// A filled control under the pointer: a primary button, an on badge.
	function hoverOn(c) {
		return Qt.lighter(c, 1.15);
	}

	// Hairlines around tiles, rows and buttons: a tint of the text colour, so
	// they sit on frosted glass and on solid panels alike.
	readonly property color tileBorder: alpha(textMain, 0.08)
	readonly property color tileBorderHover: alpha(textMain, 0.18)

	// Frosted glass, matching Ghostty (arch.conf), over Hyprland's blur.
	function glass(c) {
		return alpha(c, 0.78);
	}
	readonly property color surface: glass(bgMain)
	readonly property color surfaceHover: glass(bgCard)
	readonly property color raised: alpha(textMain, 0.05)

	// Hover, selection and fades; movement (cards, lists, scrolling).
	readonly property int animNormal: ui.animation?.duration ?? 360
	readonly property int animFast: Math.round(animNormal / 2)

	// Cubic bezier control points matching Hyprland:
	// easeOutQuint = { { 0.23, 1 }, { 0.32, 1 } }
	readonly property var easeOutQuint: [ 0.23, 1.0, 0.32, 1.0, 1.0, 1.0 ]

	// --- Wallpaper state (~/.cache/wallpaper/current & `wallpaper` CLI) ------
	property string wallpaperPath: ""
	readonly property string wallpaperUrl: fileUrl(previewWallpaperPath !== "" ? previewWallpaperPath : wallpaperPath)
	readonly property string wallpaperName: wallpaperPath.replace(/^.*\//, "").replace(/\.[^.]*$/, "")
	property var wallpapers: []
	property var wallpaperThumbs: ({})
	signal wallpaperSwitched()

	function fileUrl(path: string): string {
		return path === "" ? "" : "file://" + path.split("/").map(encodeURIComponent).join("/");
	}

	function wallpaperPathFor(stem: string): string {
		if (!stem)
			return "";
		return wallpapers.find(p => p.replace(/^.*\//, "").replace(/\.[^.]*$/, "") === stem) ?? "";
	}

	function wallpaperThumbUrl(path: string): string {
		return fileUrl(wallpaperThumbs[path] || path);
	}

	function refreshWallpapers(): void {
		if (!wallpaperListProc.running)
			wallpaperListProc.running = true;
	}

	function setWallpaper(p: string): void {
		Quickshell.execDetached([Commands.libexec + "wallpaper", "set", p]);
	}

	function wallpaperDecodeSize(screen): size {
		if (!screen)
			return Qt.size(0, 0);
		return Qt.size(screen.width * screen.devicePixelRatio, screen.height * screen.devicePixelRatio);
	}

	Process {
		id: wallpaperListProc
		command: [Commands.libexec + "wallpaper", "thumbs"]
		stdout: StdioCollector {
			onStreamFinished: {
				var list = [];
				var thumbs = {};
				for (var line of this.text.split("\n")) {
					if (line === "")
						continue;
					var tab = line.indexOf("\t");
					var orig = tab >= 0 ? line.slice(0, tab) : line;
					list.push(orig);
					thumbs[orig] = tab >= 0 ? line.slice(tab + 1) : orig;
				}
				theme.wallpaperThumbs = thumbs;
				theme.wallpapers = list;
			}
		}
	}

	FileView {
		path: (Quickshell.env("XDG_CACHE_HOME") || Quickshell.env("HOME") + "/.cache") + "/wallpaper/current"
		blockLoading: true
		printErrors: false
		watchChanges: true
		onFileChanged: reload()
		onLoaded: {
			var next = this.text().trim();
			if (next === "")
				return;
			if (theme.committedWallpaper !== "" && next === theme.committedWallpaper) {
				theme.committedWallpaper = "";
				theme.previewWallpaperPath = "";
			}
			if (next === theme.wallpaperPath)
				return;
			var first = theme.wallpaperPath === "";
			theme.wallpaperPath = next;
			if (!first)
				theme.wallpaperSwitched();
		}
	}
}
