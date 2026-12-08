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

-- Reusable stateful fake compositor adapter for testing workspaces.create(env) cleanly.
local function make_fake_hl(init)
	local f = {
		monitors = init.monitors or {},
		workspaces = init.workspaces or {},
		windows = init.windows or {},
		active_ws = init.active_ws,
		active_win = init.active_win,
		configs = init.configs or {},
		applied_configs = {},
		dpms = {},
		moved_ws = {},
		changed_ids = {},
		focus_calls = {},
		floated = {},
		resized = {},
		moved_win = {},
		dispatches = {},
		on_ws_move = init.on_ws_move,
	}
	f.hl = {
		dsp = make_dsp_proxy(nil),
		monitor = noop,
		config = function(tbl)
			table.insert(f.applied_configs, tbl)
		end,
		get_config = function(k)
			return f.configs[k] ~= nil and f.configs[k] or false
		end,
		timer = _G.hl.timer,
		get_monitors = function() return f.monitors end,
		get_monitor = function(name)
			for _, m in ipairs(f.monitors) do
				if m.name == name then return m end
			end
			return nil
		end,
		get_workspaces = function() return f.workspaces end,
		get_workspace = function(id)
			for _, ws in ipairs(f.workspaces) do
				if ws.id == id then return ws end
			end
			return nil
		end,
		get_active_workspace = function() return f.active_ws end,
		get_active_special_workspace = function() return nil end,
		get_active_window = function() return f.active_win end,
		get_windows = function(opts)
			if type(opts) ~= "table" then return f.windows end
			local out = {}
			for _, w in ipairs(f.windows) do
				local ok_ws = opts.workspace == nil or w.workspace == opts.workspace
				local ok_map = opts.mapped == nil or w.mapped == opts.mapped
				local ok_fl = opts.floating == nil or w.floating == opts.floating
				if ok_ws and ok_map and ok_fl then table.insert(out, w) end
			end
			return out
		end,
		get_window = function(sel)
			for _, w in ipairs(f.windows) do
				if sel == "address:" .. w.address then return w end
			end
			return nil
		end,
		dispatch = function(cmd)
			table.insert(f.dispatches, cmd)
			if type(cmd) ~= "table" or type(cmd.args[1]) ~= "table" then return end
			local a = cmd.args[1]
			if cmd.kind == "dpms" then
				f.dpms[a.monitor] = a.action
			elseif cmd.kind == "workspace.move" then
				f.moved_ws[a.workspace] = a.monitor
				local target_m
				for _, m in ipairs(f.monitors) do
					if m.name == a.monitor then target_m = m end
				end
				for _, ws in ipairs(f.workspaces) do
					if ws.id == a.workspace and target_m then
						ws.monitor = target_m
						target_m.active_workspace = ws
						if f.on_ws_move then f.on_ws_move(ws, target_m) end
						break
					end
				end
			elseif cmd.kind == "workspace.change_id" then
				f.changed_ids[a.workspace] = a.id
				for _, ws in ipairs(f.workspaces) do
					if ws.id == a.workspace then
						ws.id = a.id
						ws.name = tostring(a.id)
						break
					end
				end
			elseif cmd.kind == "focus" then
				table.insert(f.focus_calls, a)
				if a.workspace then
					for _, ws in ipairs(f.workspaces) do
						if ws.id == a.workspace then
							f.active_ws = ws
							if ws.monitor then ws.monitor.active_workspace = ws end
							break
						end
					end
				elseif a.window then
					f.active_win = a.window
				end
			elseif cmd.kind == "window.float" and a.window then
				a.window.floating = (a.action == "set")
				f.floated[a.window.address] = a.action
			elseif cmd.kind == "window.resize" and a.window then
				a.window.size = { x = a.x, y = a.y }
				f.resized[a.window.address] = { x = a.x, y = a.y }
			elseif cmd.kind == "window.move" and a.window then
				if a.x and a.y then
					a.window.at = { x = a.x, y = a.y }
					f.moved_win[a.window.address] = { x = a.x, y = a.y }
				elseif a.workspace then
					f.moved_win[a.window.address] = { workspace = a.workspace }
				end
			end
		end,
	}
	return f
end

local ws_mod = require("hyprland.workspaces")

-- 1. toggle_floating floats non-pinned windows and clamps oversized ones below the bar.
do
	local mon = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, focused = true }
	local ws1 = { id = 1, name = "1", monitor = mon, windows = 3, special = false }
	local fake = make_fake_hl({
		monitors = { mon },
		workspaces = { ws1 },
		active_ws = ws1,
		configs = { ["general.gaps_out"] = { top = 4, right = 0, bottom = 0, left = 0 }, ["general.border_size"] = 2 },
		windows = {
			{ address = "0x1", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 0, y = 0 }, size = { x = 2200, y = 1200 } },
			{ address = "0x2", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 50, y = 50 }, size = { x = 800, y = 600 } },
			{ address = "0x3", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = true, floating = true, fullscreen = 0, at = { x = 10, y = 10 }, size = { x = 300, y = 200 } },
		},
	})
	local eng = ws_mod.create({ hl = fake.hl })
	eng.toggle_floating()
	if fake.floated["0x1"] ~= "set" or fake.floated["0x2"] ~= "set" or fake.floated["0x3"] ~= nil then
		die("toggle_floating did not float all non-pinned windows")
	end
	if not fake.resized["0x1"] or fake.resized["0x1"].x ~= 1916 or fake.resized["0x1"].y ~= 1042 then
		die("toggle_floating did not clamp oversized floating window to usable area below bar")
	end
	if not fake.moved_win["0x1"] or fake.moved_win["0x1"].x ~= 2 or fake.moved_win["0x1"].y ~= 36 then
		die("toggle_floating did not keep floating window below bar")
	end
	fake.floated = {}
	eng.toggle_floating()
	if fake.floated["0x1"] ~= "unset" or fake.floated["0x2"] ~= "unset" or fake.floated["0x3"] ~= nil then
		die("second toggle_floating did not tile all non-pinned windows back")
	end
end

-- 2. workspace.active event handlers accept Hyprland event payloads without crashing.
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

-- 3. Lid close parks eDP-1, moves workspace to DP-3, restores active workspace/window, parks ghost ws to 999,
--    compacts visible ids, and lid open unparks + turns DPMS back on.
do
	local ws_edp = { id = 1, name = "1", windows = 1, special = false }
	local ws_ext = { id = 2, name = "2", windows = 2, special = false }
	local ws_edp_empty = { id = 3, name = "3", windows = 0, special = false }
	local edp = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = false, active_workspace = ws_edp }
	local ext = { id = 1, name = "DP-3", x = 1920, y = 0, width = 2560, height = 1440, scale = 1, transform = 0, focused = true, active_workspace = ws_ext }
	ws_edp.monitor, ws_ext.monitor, ws_edp_empty.monitor = edp, ext, edp
	local ext_win = { address = "0xext", workspace = ws_ext }
	local fake
	fake = make_fake_hl({
		monitors = { edp, ext },
		workspaces = { ws_edp, ws_ext },
		active_ws = ws_ext,
		active_win = ext_win,
		on_ws_move = function()
			table.insert(fake.workspaces, ws_edp_empty)
		end,
	})
	local eng = ws_mod.create({ hl = fake.hl, machine = { laptop = { output = "eDP-1" }, monitors = {} } })
	eng.wake(false, true)
	if eng.is_parked() ~= "eDP-1" or fake.dpms["eDP-1"] ~= "off" or fake.moved_ws[1] ~= "DP-3" then
		die("wake(false, true) did not park eDP-1, move workspace, and turn DPMS off")
	end
	if ext.active_workspace ~= ws_ext then
		die("lid close left external monitor on moved laptop workspace instead of restoring its own")
	end
	if ws_edp_empty.id ~= eng.PARKED_WS then
		die("lid close did not park eDP-1's empty workspace to PARKED_WS")
	end
	if fake.active_win ~= ext_win then
		die("lid close did not restore active window on external monitor")
	end
	fake.dpms = {}
	eng.wake(false, false)
	if eng.is_parked() ~= nil or fake.dpms["eDP-1"] ~= "on" then
		die("wake(false, false) did not unpark eDP-1 and turn DPMS back on")
	end
end

-- 4. compact() breaks renumbering cycles and reserves free id 1 before focused occupied first workspace.
do
	local left = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local right = { id = 1, name = "DP-1", x = 1920, y = 0, width = 2560, height = 1440, scale = 1, transform = 0 }
	local a = { id = 5, name = "5", monitor = left, windows = 1, special = false }
	local b = { id = 2, name = "2", monitor = right, windows = 1, special = false }
	local c = { id = 3, name = "3", monitor = right, windows = 1, special = false }
	local fake = make_fake_hl({
		monitors = { left, right },
		workspaces = { a, b, c },
		active_ws = a,
	})
	local eng = ws_mod.create({ hl = fake.hl, machine = { laptop = { output = "eDP-1" }, monitors = {} } })
	eng.compact()
	-- Focused left monitor's first workspace `a` has windows -> id 1 reserved for left-swipe, so a=2, b=3, c=4.
	if a.id ~= 2 or b.id ~= 3 or c.id ~= 4 then
		die(string.format("compact() produced unexpected ids: a=%d b=%d c=%d (expected 2,3,4)", a.id, b.id, c.id))
	end
	local last_cfg = fake.applied_configs[#fake.applied_configs]
	if not last_cfg or not last_cfg.gestures or last_cfg.gestures.workspace_swipe_use_r ~= true then
		die("sync_swipe() did not enable workspace_swipe_use_r on occupied first workspace")
	end
end

-- 5. spread() moves spare workspaces onto an empty monitor and compacts the row.
do
	local m1 = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local m2 = { id = 1, name = "DP-1", x = 1920, y = 0, width = 2560, height = 1440, scale = 1, transform = 0 }
	local ws1 = { id = 1, name = "1", monitor = m1, windows = 1, special = false }
	local ws2 = { id = 2, name = "2", monitor = m1, windows = 1, special = false }
	local w1 = { address = "0xa", workspace = ws1, mapped = true }
	local w2 = { address = "0xb", workspace = ws2, mapped = true }
	local fake = make_fake_hl({
		monitors = { m1, m2 },
		workspaces = { ws1, ws2 },
		windows = { w1, w2 },
		active_ws = ws1,
		active_win = w1,
	})
	local eng = ws_mod.create({ hl = fake.hl, machine = { laptop = { output = "eDP-1" }, monitors = {} } })
	eng.spread()
	if ws2.monitor ~= m2 or fake.active_win ~= w1 then
		die("spread() did not move spare workspace to empty monitor while preserving active window")
	end
end

-- 6. step() walks the row and allocates a new workspace past its end when non-empty.
do
	local m1 = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local ws1 = { id = 1, name = "1", monitor = m1, windows = 1, special = false }
	local ws2 = { id = 2, name = "2", monitor = m1, windows = 1, special = false }
	local fake = make_fake_hl({ monitors = { m1 }, workspaces = { ws1, ws2 }, active_ws = ws1 })
	local eng = ws_mod.create({ hl = fake.hl })
	eng.step("right")
	if fake.active_ws ~= ws2 then
		die("step('right') did not focus next workspace in row")
	end
	eng.step("right")
	local last_focus = fake.focus_calls[#fake.focus_calls]
	if not last_focus or last_focus.workspace ~= 3 then
		die("step('right') past end of non-empty row did not allocate id 3")
	end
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

if arg[2] == "--dump-binds" then
	local seen = {}
	for _, b in ipairs(state.binds) do
		if type(b) == "table" and type(b.desc) == "string" and b.desc ~= "" and not seen[b.desc] then
			seen[b.desc] = true
			print(b.desc)
		end
	end
else
	print(string.format("hyprland.lua ok: %d binds, %d window rules, %d configs", #state.binds, #state.window_rules, #state.configs))
end
