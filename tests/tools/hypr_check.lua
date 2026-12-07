#!/usr/bin/env lua
-- Executes home/.config/hypr/hyprland.lua under a mock `hl` API and checks:
--   - clean load and startup event handlers (config.reloaded, hyprland.start)
--   - no duplicate keybinds (same submap + mods + key + flags)
--   - no catch-all window rule shadowing an earlier specific rule
--   - util.lua nil-safety when compositor APIs return nil
--
-- Usage: lua tests/tools/hypr_check.lua REPO

local function die(msg)
	io.stderr:write("hypr_check: " .. msg .. "\n")
	os.exit(1)
end

local repo = arg[1]
if not repo or repo == "" then
	die("usage: hypr_check.lua REPO")
end

local hypr_dir = repo .. "/home/.config/hypr"
package.path = hypr_dir .. "/?.lua;" .. hypr_dir .. "/?/init.lua;" .. package.path

local state = { binds = {}, window_rules = {}, configs = {}, events = {}, dispatches = {} }

local function make_dsp_proxy(prefix)
	return setmetatable({}, {
		__index = function(_, key)
			local name = prefix and (prefix .. "." .. key) or key
			return setmetatable({ _name = name }, {
				__call = function(_, ...)
					return { kind = name, args = { ... } }
				end,
				__index = function(_, sub)
					return make_dsp_proxy(name)[sub]
				end,
			})
		end,
	})
end

local noop = function() end
local mock_monitors = {
	{ id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, active_workspace = { id = 1, name = "1" }, focused = true, disabled = false },
}
local mock_workspaces = {
	{ id = 1, name = "1", monitor = mock_monitors[1], windows = 1, has_fullscreen = false },
}

_G.hl = {
	dsp = make_dsp_proxy(nil),
	config = function(tbl) table.insert(state.configs, tbl) end,
	get_config = function() return false end,
	env = noop,
	exec_cmd = noop,
	bind = function(spec, _, opts)
		if type(spec) == "string" then
			local mods, key = {}, nil
			for part in spec:gmatch("[^+]+") do
				local trimmed = part:match("^%s*(.-)%s*$")
				if trimmed ~= "" then
					table.insert(mods, trimmed)
				end
			end
			key = table.remove(mods)
			opts = type(opts) == "table" and opts or {}
			table.insert(state.binds, {
				mods = mods,
				key = key,
				desc = opts.description,
				submap = opts.submap,
				release = opts.release,
				locked = opts.locked,
				["repeat"] = opts.repeating,
				mouse = opts.mouse,
				transparent = opts.transparent,
				non_consuming = opts.non_consuming,
				ignore_mods = opts.ignore_mods,
			})
		else
			table.insert(state.binds, spec)
		end
	end,
	define_submap = noop,
	window_rule = function(spec) table.insert(state.window_rules, spec) end,
	layer_rule = noop,
	workspace_rule = noop,
	animation = noop,
	curve = noop,
	gesture = noop,
	monitor = noop,
	on = function(event, fn)
		state.events[event] = state.events[event] or {}
		table.insert(state.events[event], fn)
	end,
	timer = function(fn, opts)
		local t = { fn = fn, opts = opts or {}, enabled = true }
		function t:enable() self.enabled = true end
		function t:disable() self.enabled = false end
		function t:set_enabled(v) self.enabled = not not v end
		function t:is_enabled() return self.enabled end
		function t:restart() self.enabled = true end
		function t:reset() self.enabled = true end
		return t
	end,
	dispatch = function(cmd)
		table.insert(state.dispatches, cmd)
		if #state.dispatches > 500 then
			error("dispatch loop detected (>500 dispatches during load)")
		end
		if type(cmd) == "table" and cmd.kind == "workspace.change_id" and type(cmd.args[1]) == "table" then
			local req = cmd.args[1]
			for _, ws in ipairs(mock_workspaces) do
				if ws.id == req.workspace then
					ws.id = req.id
					ws.name = tostring(req.id)
					break
				end
			end
		end
	end,
	get_monitors = function() return mock_monitors end,
	get_monitor = function(name)
		for _, m in ipairs(mock_monitors) do
			if m.name == name then return m end
		end
		return nil
	end,
	get_monitor_at = function() return mock_monitors[1] end,
	get_monitor_at_cursor = function() return mock_monitors[1] end,
	get_workspaces = function() return mock_workspaces end,
	get_workspace = function(id)
		for _, ws in ipairs(mock_workspaces) do
			if ws.id == id then return ws end
		end
		return nil
	end,
	get_active_workspace = function() return mock_workspaces[1] end,
	get_active_special_workspace = function() return nil end,
	get_windows = function() return {} end,
	get_window = function() return nil end,
	get_active_window = function() return nil end,
	get_cursor_pos = function() return { x = 100, y = 100 } end,
	get_current_submap = function() return "" end,
}

local ok, err = pcall(dofile, hypr_dir .. "/hyprland.lua")
if not ok then
	die("failed to load hyprland.lua: " .. tostring(err))
end

for _, ev in ipairs({ "config.reloaded", "hyprland.start" }) do
	for _, fn in ipairs(state.events[ev] or {}) do
		local hok, herr = pcall(fn)
		if not hok then
			die(ev .. " handler crashed: " .. tostring(herr))
		end
	end
end

-- Check hyprland.util helpers under rotated monitor and nil API returns.
local util = require("hyprland.util")
local rw, rh = util.logical_size({ width = 1920, height = 1080, scale = 1.5, transform = 1 })
if math.abs(rw - 720) > 0.01 or math.abs(rh - 1280) > 0.01 then
	die(string.format("util.logical_size rotated mismatch: got %s x %s", tostring(rw), tostring(rh)))
end
_G.hl.get_cursor_pos = function() return nil end
util.refresh_pointer()
util.focus_dim(true)
util.focus_dim(false)

-- Check workspaces.toggle_floating floats all non-pinned windows on the active workspace
-- and clamps oversized floating windows to the usable area below the bar.
do
	local ws_mod = require("hyprland.workspaces")
	local mock_wins = {
		{ address = "0x1", workspace = mock_workspaces[1], monitor = mock_monitors[1], mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 0, y = 0 }, size = { x = 2200, y = 1200 } },
		{ address = "0x2", workspace = mock_workspaces[1], monitor = mock_monitors[1], mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 50, y = 50 }, size = { x = 800, y = 600 } },
		{ address = "0x3", workspace = mock_workspaces[1], monitor = mock_monitors[1], mapped = true, hidden = false, pinned = true, floating = true, fullscreen = 0, at = { x = 10, y = 10 }, size = { x = 300, y = 200 } },
	}
	local prev_get_windows, prev_get_window, prev_get_config, prev_dispatch = _G.hl.get_windows, _G.hl.get_window, _G.hl.get_config, _G.hl.dispatch
	local floated, resized, moved = {}, {}, {}
	_G.hl.get_windows = function() return mock_wins end
	_G.hl.get_window = function(sel)
		for _, w in ipairs(mock_wins) do
			if sel == "address:" .. w.address then return w end
		end
		return nil
	end
	_G.hl.get_config = function(key)
		if key == "general.gaps_out" then return { top = 4, right = 0, bottom = 0, left = 0 } end
		if key == "general.border_size" then return 2 end
		return false
	end
	_G.hl.dispatch = function(cmd)
		if type(cmd) == "table" and type(cmd.args[1]) == "table" then
			local a = cmd.args[1]
			if cmd.kind == "window.float" and a.window then
				a.window.floating = (a.action == "set")
				floated[a.window.address] = a.action
			elseif cmd.kind == "window.resize" and a.window then
				a.window.size = { x = a.x, y = a.y }
				resized[a.window.address] = { x = a.x, y = a.y }
			elseif cmd.kind == "window.move" and a.window then
				a.window.at = { x = a.x, y = a.y }
				moved[a.window.address] = { x = a.x, y = a.y }
			end
		end
	end
	ws_mod.toggle_floating()
	if floated["0x1"] ~= "set" or floated["0x2"] ~= "set" or floated["0x3"] ~= nil then
		die("toggle_floating did not float all non-pinned windows")
	end
	if not resized["0x1"] or resized["0x1"].x ~= 1916 or resized["0x1"].y ~= 1042 then
		die("toggle_floating did not clamp oversized floating window to usable area below bar")
	end
	if not moved["0x1"] or moved["0x1"].x ~= 2 or moved["0x1"].y ~= 36 then
		die("toggle_floating did not keep floating window below bar")
	end
	floated = {}
	ws_mod.toggle_floating()
	if floated["0x1"] ~= "unset" or floated["0x2"] ~= "unset" or floated["0x3"] ~= nil then
		die("second toggle_floating did not tile all non-pinned windows back")
	end
	_G.hl.get_windows, _G.hl.get_window, _G.hl.get_config, _G.hl.dispatch = prev_get_windows, prev_get_window, prev_get_config, prev_dispatch
end

-- Check workspace event handlers accept Hyprland event payloads without crashing (sync_swipe depth bug).
do
	mock_workspaces[1].id = 1
	mock_workspaces[1].name = "1"
	mock_workspaces[1].windows = 1
	for _, fn in ipairs(state.events["workspace.active"] or {}) do
		local hok, herr = pcall(fn, mock_workspaces[1])
		if not hok then
			die("workspace.active handler crashed with event payload: " .. tostring(herr))
		end
	end
end

-- Check monitors.lua parks/turns off eDP-1 when lid closes with an external screen,
-- restores the external monitor's active workspace instead of jumping to the moved laptop workspace,
-- parks eDP-1's empty workspace to 999, and unparks + turns DPMS back on when lid opens.
do
	local prev_laptop = util.machine.laptop
	local prev_monitors = mock_monitors
	local prev_workspaces = mock_workspaces
	local prev_active_ws = _G.hl.get_active_workspace
	local prev_active_win = _G.hl.get_active_window
	local prev_dispatch = _G.hl.dispatch
	local prev_bind = _G.hl.bind
	local prev_mod = package.loaded["hyprland.monitors"]
	local dpms_calls, moved_ws, focus_calls, changed_ids = {}, {}, {}, {}
	_G.hl.bind = noop

	local ws_edp = { id = 1, name = "1", windows = 1, special = false }
	local ws_ext = { id = 2, name = "2", windows = 2, special = false }
	local ws_edp_empty = { id = 3, name = "3", windows = 0, special = false }
	local edp = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = false, disabled = false, active_workspace = ws_edp }
	local ext = { id = 1, name = "DP-3", x = 1920, y = 0, width = 2560, height = 1440, scale = 1, transform = 0, focused = true, disabled = false, active_workspace = ws_ext }
	ws_edp.monitor = edp
	ws_ext.monitor = ext
	ws_edp_empty.monitor = edp
	local ext_win = { address = "0xext", workspace = ws_ext }
	mock_monitors = { edp, ext }
	mock_workspaces = { ws_edp, ws_ext }
	util.machine.laptop = { output = "eDP-1" }
	_G.hl.get_active_workspace = function() return ws_ext end
	_G.hl.get_active_window = function() return ext_win end
	_G.hl.dispatch = function(cmd)
		if type(cmd) == "table" and type(cmd.args[1]) == "table" then
			local a = cmd.args[1]
			if cmd.kind == "dpms" then
				dpms_calls[a.monitor] = a.action
			elseif cmd.kind == "workspace.move" then
				moved_ws[a.workspace] = a.monitor
				-- Simulate Hyprland moving ws_edp onto ext and creating a fresh empty workspace on edp.
				ws_edp.monitor = ext
				ext.active_workspace = ws_edp
				table.insert(mock_workspaces, ws_edp_empty)
			elseif cmd.kind == "workspace.change_id" then
				changed_ids[a.workspace] = a.id
				for _, ws in ipairs(mock_workspaces) do
					if ws.id == a.workspace then
						ws.id = a.id
						ws.name = tostring(a.id)
						break
					end
				end
			elseif cmd.kind == "focus" then
				table.insert(focus_calls, a)
				if a.workspace == ws_ext.id then
					ext.active_workspace = ws_ext
				end
			end
		end
	end

	package.loaded["hyprland.monitors"] = nil
	local mon_mod = require("hyprland.monitors")
	mon_mod.wake(false, true)
	if mon_mod.parked ~= "eDP-1" or dpms_calls["eDP-1"] ~= "off" or moved_ws[1] ~= "DP-3" then
		die("monitors.wake(false, true) did not park eDP-1, move workspace, and turn DPMS off")
	end
	if ext.active_workspace ~= ws_ext then
		die("lid close left external monitor on moved laptop workspace instead of restoring its own")
	end
	if changed_ids[3] ~= mon_mod.PARKED_WS then
		die("lid close did not park eDP-1's empty workspace to PARKED_WS")
	end
	local restored_win = false
	for _, f in ipairs(focus_calls) do
		if f.window == ext_win then restored_win = true end
	end
	if not restored_win then
		die("lid close did not restore active window on external monitor")
	end
	dpms_calls = {}
	mon_mod.wake(false, false)
	if mon_mod.parked ~= nil or dpms_calls["eDP-1"] ~= "on" then
		die("monitors.wake(false, false) did not unpark eDP-1 and turn DPMS back on")
	end

	util.machine.laptop = prev_laptop
	mock_monitors = prev_monitors
	mock_workspaces = prev_workspaces
	_G.hl.get_active_workspace = prev_active_ws
	_G.hl.get_active_window = prev_active_win
	_G.hl.dispatch = prev_dispatch
	_G.hl.bind = prev_bind
	package.loaded["hyprland.monitors"] = prev_mod
end

-- Invariant 1: No duplicate keybinds (same submap + mods + key + flags).
local findings, seen_binds = {}, {}
local function norm_mods(m)
	if type(m) == "table" then
		local copy = {}
		for _, v in ipairs(m) do table.insert(copy, tostring(v):upper()) end
		table.sort(copy)
		return table.concat(copy, "+")
	end
	return tostring(m or ""):upper()
end

for _, b in ipairs(state.binds) do
	if type(b) == "table" and b.key then
		local flags = {}
		for _, flag in ipairs({ "release", "locked", "repeat", "mouse", "transparent", "non_consuming", "ignore_mods" }) do
			if b[flag] then table.insert(flags, flag) end
		end
		local sig = table.concat({ tostring(b.submap or ""), norm_mods(b.mods), tostring(b.key):lower(), table.concat(flags, ",") }, "|")
		if seen_binds[sig] then
			table.insert(findings, string.format("duplicate keybind (%s): '%s' shadows '%s'", sig, tostring(b.desc or b.key), tostring(seen_binds[sig])))
		else
			seen_binds[sig] = b.desc or b.key
		end
	end
end

-- Invariant 2: A catch-all window rule must not appear AFTER a specific rule setting the same property.
local function is_catch_all(match)
	if type(match) ~= "table" then return false end
	local count = 0
	for _ in pairs(match) do count = count + 1 end
	return count == 1 and (match.class == ".*" or match.class == "^.*$")
end

local rule_props = { "idle_inhibit", "float", "pin", "no_dim", "no_initial_focus", "opacity", "suppress_event", "workspace" }
for i, later in ipairs(state.window_rules) do
	if type(later) == "table" and is_catch_all(later.match) then
		for j = 1, i - 1 do
			local earlier = state.window_rules[j]
			if type(earlier) == "table" and not is_catch_all(earlier.match) then
				for _, prop in ipairs(rule_props) do
					if later[prop] ~= nil and earlier[prop] ~= nil and later[prop] ~= earlier[prop] then
						table.insert(findings, string.format(
							"shadowed window rule: catch-all '%s' (%s=%s) overrides '%s' (%s=%s)",
							tostring(later.name or i), prop, tostring(later[prop]),
							tostring(earlier.name or j), prop, tostring(earlier[prop])
						))
					end
				end
			end
		end
	end
end

if #state.binds < 10 then
	die("expected >= 10 binds loaded from hyprland.lua, got " .. tostring(#state.binds))
end
if #state.window_rules < 3 then
	die("expected >= 3 window rules loaded from hyprland.lua, got " .. tostring(#state.window_rules))
end
for _, msg in ipairs(findings) do
	die(msg)
end

print(string.format("hyprland.lua ok: %d binds, %d window rules, %d configs", #state.binds, #state.window_rules, #state.configs))
