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

-- Arms the keycapture submap for 30 s so a lost focus cannot trap the keyboard.
local keycapture_seq = 0
function M.keycapture(on)
	keycapture_seq = keycapture_seq + 1
	local seq = keycapture_seq
	hl.dispatch(hl.dsp.submap(on and "keycapture" or "reset"))
	if on then
		hl.timer(function()
			if keycapture_seq == seq and hl.get_current_submap() == "keycapture" then
				hl.dispatch(hl.dsp.submap("reset"))
			end
		end, { timeout = 30000, type = "oneshot" })
	end
end

return M
