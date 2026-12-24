.pragma library

// Static catalogs for Settings.qml: hidden Hyprland options, settings pages, curated
// Hyprland metadata, section icon fallbacks, and ui.toml key descriptions.

// Left out: ui.toml-managed look.lua options, Xwayland (xwayland-satellite),
// workspaces.lua-managed swipe flag, debug:*, and per-monitor VRR in Displays.
var notHere = [
	"general:gaps_in", "general:gaps_out", "general:border_size",
	"general:col.active_border", "general:col.inactive_border",
	"decoration:rounding", "decoration:rounding_power",
	"decoration:active_opacity", "decoration:inactive_opacity", "decoration:dim_special",
	"decoration:shadow:color", "xwayland:enabled", "gestures:workspace_swipe_use_r", "misc:vrr"
];

var pages = [
	{ key: "displays", label: "Displays", icon: "monitor", keywords: "monitors screens arrangement", desc: "Resolution, refresh rate, scale, rotation and brightness" },
	{ key: "appearance", label: "Appearance", icon: "droplet", keywords: "theme look colors wallpaper", desc: "Wallpaper, accents, window borders, gaps, blur and fonts", subs: ["Wallpaper", "Colors", "Windows", "Effects", "Text", "Pointer", "Apps"] },
	{ key: "desktop", label: "Desktop", icon: "layout-grid", keywords: "bar position quick actions clock focus record debug", desc: "Bar layout and position, quick actions, clock, weather, warm light, focus, recording and debug mode", subs: ["Bar", "Quick actions", "Clock", "Weather", "Warm light", "Focus", "Recording", "Debug"] },
	{ key: "apps", label: "Apps", icon: "package", keywords: "default apps browser editor pdf files image video audio hidden", desc: "Default apps for links and files, and hidden launcher entries", subs: ["Default apps", "Launcher"] },
	{ key: "windows", label: "Windows", icon: "app-window", desc: "Tiling layout, focus behavior and resizing" },
	{ key: "keyboard", label: "Keyboard", icon: "keyboard", desc: "Shortcuts, keyboard layout and key repeat", subs: ["", "Typing"] },
	{ key: "mouse", label: "Mouse & touchpad", icon: "mouse", desc: "Pointer speed, acceleration, scrolling and touchpad", subs: ["Mouse", "Touchpad", "Pointer"] },
	{ key: "idle", label: "Idle & sleep", icon: "hourglass", keywords: "battery power profile suspend lock screensaver", desc: "Screensaver, lock, screen off, sleep timeouts, power profile and battery care", subs: ["Screensaver", "Timeouts", "Power", "Battery"] },
	{ key: "advanced", label: "Advanced", icon: "code", keywords: "hyprland options", desc: "Theme colors, lock screen and every Hyprland option" }
];

var curated = {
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
};

var hyprIcons = {
	general: "layout-grid", decoration: "sparkles", animations: "activity", input: "keyboard",
	gestures: "hand", group: "layout-grid", misc: "code", binds: "keyboard", cursor: "mouse",
	render: "eye", dwindle: "layout-grid", master: "layout-grid", scrolling: "layout-grid"
};

var uiMeta = {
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
};
