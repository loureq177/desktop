-- Shared Hyprland Lua helpers: XDG user-file loading, rotated monitor geometry,
-- and small actions invoked by Quickshell so they stay under lua-language-server.

local M = {}

function M.config_dir()
	return os.getenv("XDG_CONFIG_HOME") or (os.getenv("HOME") .. "/.config")
end

-- dofile (not require, which errors even in pcall); returns {} when missing or invalid.
function M.load_table(rel)
	local ok, t = pcall(dofile, M.config_dir() .. "/" .. rel)
	return ok and type(t) == "table" and t or {}
end

local function list(t)
	return type(t) == "table" and t or {}
end

-- Machine-local overrides (local.lua) and apply-apps output (apps/apps.lua).
local raw_machine = M.load_table("hypr/local.lua")
M.machine = {
	keyboard = list(raw_machine.keyboard),
	env = type(raw_machine.env) == "function" and raw_machine.env or function(_) end,
	binds = type(raw_machine.binds) == "function" and raw_machine.binds or function(_, _) end,
	laptop = type(raw_machine.laptop) == "table" and raw_machine.laptop or nil,
	monitors = list(raw_machine.monitors),
	autostart = list(raw_machine.autostart),
}

local raw_apps = M.load_table("apps/apps.lua")
M.apps = {
	browser = type(raw_apps.browser) == "table" and raw_apps.browser or { exec = "firefox" },
	specials = type(raw_apps.specials) == "table" and raw_apps.specials or {},
}

-- Logical size of monitor `m`, accounting for 90°/270° rotation.
function M.logical_size(m)
	local w, h = m.width / m.scale, m.height / m.scale
	if (m.transform or 0) % 2 == 1 then
		return h, w
	end
	return w, h
end

local bar_is_bottom = nil

-- Whether the shell bar sits on the bottom edge (persisted in quickshell/prefs.json).
function M.bar_bottom()
	if bar_is_bottom == nil then
		local f = io.open(M.config_dir() .. "/quickshell/prefs.json")
		if f ~= nil then
			local text = f:read("*a") or ""
			f:close()
			bar_is_bottom = text:match('"barPosition"%s*:%s*"bottom"') ~= nil
		else
			bar_is_bottom = false
		end
	end
	return bar_is_bottom
end

-- Live-updates bar edge cache and outer gaps when Settings flips top/bottom bar position.
function M.set_bar_position(pos)
	bar_is_bottom = pos == "bottom"
	local ok, ui = pcall(require, "ui")
	if not ok or type(ui) ~= "table" then
		return
	end
	local g = ui.spacing.gaps_out
	local edge = g + ui.bar.top_gap
	hl.config({
		general = {
			gaps_out = bar_is_bottom and { top = g, right = g, bottom = edge, left = g }
				or { top = edge, right = g, bottom = g, left = g },
		},
	})
	if ui.spacing.fill_single then
		hl.workspace_rule({
			workspace = "w[tv1]s[false]",
			gaps_out = {
				top = bar_is_bottom and 0 or ui.bar.top_gap,
				right = 0,
				bottom = bar_is_bottom and ui.bar.top_gap or 0,
				left = 0,
			},
			gaps_in = 0,
			no_shadow = true,
		})
	end
end

-- Moving the cursor to where it already is hands the pointer to whatever lies under it.
-- follow_mouse 2 for that moment: the keyboard stays, a pointer at rest has chosen nothing.
function M.refresh_pointer()
	local c = hl.get_cursor_pos()
	if c == nil then
		return
	end
	local was = hl.get_config("input.follow_mouse")
	hl.config({ input = { follow_mouse = 2 } })
	hl.dispatch(hl.dsp.cursor.move({ x = c.x, y = c.y }))
	hl.config({ input = { follow_mouse = was } })
end

local focus = require("hyprland.focus")
M.focus_when_free = focus.focus_when_free
M.focus_app = focus.focus_app
M.select_tab = focus.select_tab
M.focus_source = focus.focus_source

-- Closes every window on special workspace `name`, removing it.
function M.close_special(name)
	for _, w in ipairs(hl.get_windows({ workspace = "special:" .. name })) do
		hl.dispatch(hl.dsp.window.close({ window = w }))
	end
end

-- Focus mode dims inactive windows even with dimming normally off, restoring on exit.
local focus_dim_was = nil
function M.focus_dim(on)
	if on then
		if focus_dim_was == nil then
			focus_dim_was = {
				hl.get_config("decoration.dim_inactive"),
				hl.get_config("decoration.dim_strength"),
			}
		end
		hl.config({ decoration = { dim_inactive = true, dim_strength = 0.4 } })
	elseif focus_dim_was ~= nil then
		hl.config({
			decoration = { dim_inactive = focus_dim_was[1], dim_strength = focus_dim_was[2] },
		})
		focus_dim_was = nil
	end
end

return M
