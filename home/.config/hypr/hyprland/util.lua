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

-- Snaps Hyprland's 2-decimal rounded scales back to exact N/120 steps (e.g. 1.33 -> 160/120).
function M.snap_scale(s)
	local v = tonumber(s) or 1
	if v <= 0 then
		return 1
	end
	local k = math.floor(v * 120 + 0.5)
	if k > 0 and math.abs(v - k / 120) < 0.005 then
		return k / 120
	end
	return v
end

-- Logical size of monitor `m`, accounting for 90°/270° rotation and optional saved overrides.
function M.logical_size(m, override)
	local raw_w, raw_h = m.width, m.height
	if type(override) == "table" and type(override.mode) == "string" then
		local mw, mh = override.mode:match("^(%d+)x(%d+)")
		if mw ~= nil and mh ~= nil then
			raw_w, raw_h = tonumber(mw), tonumber(mh)
		end
	end
	local scale = M.snap_scale((type(override) == "table" and override.scale) or m.scale)
	local transform = (type(override) == "table" and override.transform ~= nil) and override.transform
		or (m.transform or 0)
	local w = math.floor(raw_w / scale + 0.5)
	local h = math.floor(raw_h / scale + 0.5)
	if transform % 2 == 1 then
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

-- Focuses window `address` once no layer holds the keyboard: Hyprland refuses it the focus till
-- then, and a closing panel lets go a frame or two after it was told.
function M.focus_when_free(address, tries)
	tries = tries or 30
	for _, l in ipairs(hl.get_layers() or {}) do
		if l.keyboard_interactivity == 1 then
			if tries > 0 then
				hl.timer(function()
					M.focus_when_free(address, tries - 1)
				end, { timeout = 10, type = "oneshot" })
			end
			return
		end
	end
	hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
end

-- Focuses a mapped window matching `app_class`, preferring one whose title contains `title_hint`
-- (and non-special workspaces over special ones) when multiple windows share the class.
function M.focus_app(app_class, title_hint)
	local cls = type(app_class) == "string" and app_class:lower() or ""
	if cls == "" then
		return
	end
	local hint = type(title_hint) == "string" and title_hint:lower() or ""
	local best, best_rank, best_age = nil, -1, math.huge
	for _, w in ipairs(hl.get_windows({ mapped = true }) or {}) do
		local wcls = type(w.class) == "string" and w.class:lower() or ""
		if wcls == cls then
			local special = w.workspace ~= nil and w.workspace.special
			local title_hit = hint ~= "" and type(w.title) == "string" and w.title:lower():find(hint, 1, true) ~= nil
			local rank = (special and 0 or 2) + (title_hit and 1 or 0)
			local age = type(w.focus_history_id) == "number" and w.focus_history_id or math.huge
			if rank > best_rank or (rank == best_rank and age < best_age) then
				best, best_rank, best_age = w, rank, age
			end
		end
	end
	if best ~= nil then
		hl.dispatch(hl.dsp.focus({ window = best }))
		return
	end
	local escaped = app_class:gsub("([%.%+%*%?%^%$%(%)%[%]%{%}%|%\\])", "\\%1")
	hl.dispatch(hl.dsp.focus({ window = "class:^(?i)" .. escaped .. "$" }))
end

-- Focuses a mapped window owned by `pid`, preferring non-special workspaces and `title_hint`.
function M.focus_pid(pid, title_hint)
	local target = tostring(pid or ""):match("^%d+$")
	if target == nil then
		return
	end
	local hint = type(title_hint) == "string" and title_hint:lower() or ""
	local best, best_rank, best_age = nil, -1, math.huge
	for _, w in ipairs(hl.get_windows({ mapped = true }) or {}) do
		if tostring(w.pid or "") == target then
			local special = w.workspace ~= nil and w.workspace.special
			local title_hit = hint ~= "" and type(w.title) == "string" and w.title:lower():find(hint, 1, true) ~= nil
			local rank = (special and 0 or 2) + (title_hit and 1 or 0)
			local age = type(w.focus_history_id) == "number" and w.focus_history_id or math.huge
			if rank > best_rank or (rank == best_rank and age < best_age) then
				best, best_rank, best_age = w, rank, age
			end
		end
	end
	if best ~= nil and type(best.address) == "string" and best.address ~= "" then
		M.focus_when_free(best.address)
	end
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

return M
