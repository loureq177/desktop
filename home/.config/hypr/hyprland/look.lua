-- Colours, sizes and the theme come from ui.lua, which apply-ui renders from
-- ui.toml for the shell and the apps as well.

local ui = require("ui")

hl.config({
	general = {
		gaps_in = ui.spacing.gaps_in,
		-- Top: the bar's margin + gap trim on top, as much below the bar as above.
		gaps_out = {
			top = ui.spacing.gaps_out + ui.bar.top_gap,
			right = ui.spacing.gaps_out,
			bottom = ui.spacing.gaps_out,
			left = ui.spacing.gaps_out,
		},
		border_size = ui.border.size,
		col = {
			active_border = {
				colors = { ui.colors.accent_blue, ui.colors.accent_purple },
				angle = 45,
			},
			inactive_border = ui.colors.border,
		},
		resize_on_border = true,
		snap = {
			enabled = true,
		},
	},
	decoration = {
		rounding = ui.rounding.window,
		rounding_power = ui.rounding.power,
		active_opacity = ui.opacity.active,
		inactive_opacity = ui.opacity.inactive,
		-- The border tells the focused window: a dim one on another screen looks off, not unfocused.
		dim_inactive = false,
		dim_strength = 0.15,
		dim_special = ui.opacity.dim_special,
		shadow = {
			range = 16,
			render_power = 4,
			color = ui.colors.shadow,
		},
		blur = {
			passes = 3,
			-- live (non-xray) blur halves the frame rate on outputs driven through the multi-GPU blit
			xray = true,
			vibrancy = 0.4,
			noise = 0,
		},
	},
	dwindle = {
		preserve_split = true,
	},
	xwayland = {
		enabled = false,
	},
	misc = {
		force_default_wallpaper = 0,
		disable_hyprland_logo = true,
		background_color = ui.colors.shadow,
		focus_on_activate = true,
		-- hypridle wakes the screens instead, one at a time (workspaces.lua).
		key_press_enables_dpms = false,
		mouse_move_enables_dpms = false,
		allow_session_lock_restore = true,
	},
})

-- One tiled window alone fills the screen below the bar; in Focus the bar draws a band joined
-- to it (Bar.qml). Top gap as general's at gaps_out 0.
if ui.spacing.fill_single then
	hl.workspace_rule({
		workspace = "w[tv1]s[false]",
		gaps_out = { top = ui.bar.top_gap, right = 0, bottom = 0, left = 0 },
		gaps_in = 0,
		no_shadow = true,
	})
end

-- The shell drawers' curve and time, no overshoot (a resizing client would draw
-- twice). Scaled from ui.animation.duration (300 ms baseline = Hyprland speed 3).
hl.curve("easeOutQuint", { type = "bezier", points = { { 0.23, 1 }, { 0.32, 1 } } })
hl.curve("almostLinear", { type = "bezier", points = { { 0.5, 0.5 }, { 0.75, 1 } } })
hl.curve("quick", { type = "bezier", points = { { 0.15, 0 }, { 0.1, 1 } } })

local anim_scale = ((ui.animation and ui.animation.duration) or 360) / 300
local function anim_speed(base)
	return math.floor(base * anim_scale * 100 + 0.5) / 100
end

for _, animation in ipairs({
	{ leaf = "global", speed = 10, bezier = "default" },
	{ leaf = "border", speed = 3, bezier = "easeOutQuint" },
	-- Focus moving: the dim (Focus's, or set on) changes with the border.
	{ leaf = "fadeDim", speed = 3, bezier = "easeOutQuint" },
	{ leaf = "windows", speed = 3, bezier = "easeOutQuint" },
	{ leaf = "windowsIn", speed = 3, bezier = "easeOutQuint", style = "popin 80%" },
	{ leaf = "windowsOut", speed = 3, bezier = "easeOutQuint", style = "popin 85%" },
	{ leaf = "fadeIn", speed = 1.73, bezier = "almostLinear" },
	{ leaf = "fadeOut", speed = 1.46, bezier = "almostLinear" },
	{ leaf = "fade", speed = 4, bezier = "default" },
	{ leaf = "layersIn", speed = 1.79, bezier = "almostLinear", style = "fade" },
	{ leaf = "layersOut", speed = 1.39, bezier = "almostLinear", style = "fade" },
	{ leaf = "fadeLayersIn", speed = 1.79, bezier = "almostLinear" },
	{ leaf = "fadeLayersOut", speed = 1.39, bezier = "almostLinear" },
	{ leaf = "workspacesIn", speed = 3, bezier = "easeOutQuint" },
	{ leaf = "workspacesOut", speed = 3, bezier = "easeOutQuint" },
	{ leaf = "zoomFactor", speed = 7, bezier = "quick" },
	{ leaf = "specialWorkspaceIn", speed = 3, bezier = "easeOutQuint", style = "slide bottom" },
	{ leaf = "specialWorkspaceOut", speed = 3, bezier = "easeOutQuint", style = "slide top" },
}) do
	animation.speed = anim_speed(animation.speed)
	animation.enabled = true
	hl.animation(animation)
end

hl.layer_rule({
	name = "no-anim-capture",
	match = { namespace = "^(hyprpicker|selection)$" },
	no_anim = true,
})
hl.layer_rule({
	name = "no-anim-wallpaper",
	match = { namespace = "^wallpaper$" },
	no_anim = true,
})
hl.layer_rule({
	name = "blur-shell-panels",
	match = { namespace = "^quickshell$" },
	blur = true,
	-- the tray's menus, which open from the bar
	blur_popups = true,
	-- the shell animates its own panels; Hyprland's fade on top shows the
	-- card unblurred for a moment and freezes its last frame on the way out
	no_anim = true,
	-- above the backdrop dim (max 0.70), below frosted glass (0.78), so only panels get blurred
	ignore_alpha = 0.72,
})

-- Window rules. The special workspaces' own are in specials.lua.
-- Catch-all rules first so specific rules below override them cleanly.

hl.window_rule({
	name = "suppress-maximize-events",
	match = { class = ".*" },
	suppress_event = "maximize",
})

hl.window_rule({
	name = "idle-inhibit-fullscreen",
	match = { class = ".*" },
	idle_inhibit = "fullscreen",
})

-- Floating windows stay within the usable space below the bar (apply-ui bar.offset,
-- plus outer gaps and borders on both sides).
hl.window_rule({
	name = "max-floating-size",
	match = { float = true, fullscreen = false },
	max_size = string.format(
		"monitor_w-%d monitor_h-%d",
		2 * ui.spacing.gaps_out + 2 * ui.border.size,
		ui.bar.offset + 2 * ui.spacing.gaps_out + 2 * ui.border.size
	),
})

hl.window_rule({
	name = "picture-in-picture",
	match = { title = "^(Picture-in-Picture)$" },
	float = true,
	pin = true,
	idle_inhibit = "always",
})

hl.window_rule({
	name = "webcam-overlay",
	match = { title = "^(WebcamOverlay)$" },
	float = true,
	pin = true,
	no_initial_focus = true,
	no_dim = true,
	no_anim = true,
})

hl.window_rule({
	-- Steam places its toasts by X11 coordinates, which xwayland-satellite
	-- drops, so without this they float in the middle of the screen.
	name = "steam-toasts",
	match = { class = "^(steam)$", title = "^(notificationtoasts_.*)$" },
	float = true,
	pin = true,
	move = string.format(
		"monitor_w-window_w-%d monitor_h-window_h-%d",
		ui.spacing.gaps_out,
		ui.spacing.gaps_out
	),
	no_initial_focus = true,
	no_dim = true,
})

hl.window_rule({
	-- The screenshot editor: over the desktop, big enough to see the detail being drawn on.
	name = "screenshot-editor",
	match = { class = "^(com.gabm.satty)$" },
	float = true,
	size = "monitor_w*0.8 monitor_h*0.8",
	center = true,
})

hl.window_rule({
	-- Small tools and the file picker; GNOME's apps tile like the rest.
	name = "small-tools",
	match = { class = "^(org.gnome.Calculator|xdg-desktop-portal-gtk)$" },
	float = true,
	center = true,
})

hl.window_rule({
	-- Hyprland's screen-share picker floats pinned above special workspaces so
	-- opening it over Teams or another special app doesn't dismiss the special.
	name = "share-picker",
	match = { class = "^(hyprland-share-picker)$" },
	float = true,
	center = true,
	pin = true,
})

-- -- Bitwarden's popout (unlock, passkeys): a small dialog over the browser, not a tile that halves it.
-- local bitwarden = { class = "^(chrome-nngceckbapebfimnlniiiahkandclblb-.*)$", title = "^(Bitwarden)$" }
-- for key, pattern in pairs(bitwarden) do
-- 	hl.window_rule({
-- 		name = "bitwarden-popout-" .. key,
-- 		match = { [key] = pattern },
-- 		float = true,
-- 		size = "480 700",
-- 		center = true,
-- 	})
-- end

-- The pointer to its middle: with focus following the mouse, the least move sent typing back to the browser.
hl.on("window.open", function(w)
	if w == nil then
		return
	end
	local cls = type(w.class) == "string" and w.class or ""
	if not (cls:find("^chrome%-nngceckbapebfimnlniiiahkandclblb%-") or w.title == "Bitwarden") then
		return
	end
	if type(w.at) == "table" and type(w.size) == "table" then
		hl.dispatch(hl.dsp.cursor.move({ x = w.at.x + w.size.x / 2, y = w.at.y + w.size.y / 2 }))
	end
end)
