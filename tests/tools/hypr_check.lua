#!/usr/bin/env lua
-- Executes home/.config/hypr/hyprland.lua under a mock `hl` API and checks:
--   - clean load and startup event handlers (config.reloaded, hyprland.start)
--   - no duplicate keybinds (same submap + mods + key + flags)
--   - core navigation keybinds registered (SUPER+1..9, H/J/K/L, launcher, lock, specials)
--   - no catch-all window rule shadowing an earlier specific rule
--   - workspace, special-workspace, and util behavior (default mode)
--   - config load + navigation dispatch latency budget (--bench [budget_ms])
--
-- Usage: lua tests/tools/hypr_check.lua REPO [--load-only | --dump-binds | --bench [budget_ms]]

local function die(msg)
	io.stderr:write("hypr_check: " .. msg .. "\n")
	os.exit(1)
end

local repo = arg[1]
if not repo or repo == "" then
	die("usage: hypr_check.lua REPO [--load-only | --dump-binds | --bench [budget_ms]]")
end
local mode = arg[2] or ""

local hypr_dir = repo .. "/home/.config/hypr"
package.path = hypr_dir .. "/?.lua;" .. hypr_dir .. "/?/init.lua;" .. package.path

-- Isolate XDG_RUNTIME_DIR so invoking hypr_check.lua directly never writes
-- quickshell-lock-on-start into the live desktop session.
local orig_getenv = os.getenv
os.getenv = function(name)
	if name == "XDG_RUNTIME_DIR" then
		return nil
	end
	return orig_getenv(name)
end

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
	{ id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, active_workspace = { id = 1, name = "1" }, focused = true, enabled = true },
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
	get_layers = function() return {} end,
	get_cursor_pos = function() return { x = 100, y = 100 } end,
	get_current_submap = function() return "" end,
}

local t_load_start = os.clock()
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
local load_ms = (os.clock() - t_load_start) * 1000

if mode == "--dump-binds" then
	local seen = {}
	for _, b in ipairs(state.binds) do
		if type(b) == "table" and type(b.desc) == "string" and b.desc ~= "" and not seen[b.desc] then
			seen[b.desc] = true
			print(b.desc)
		end
	end
	os.exit(0)
end

-- Invariant 1: No duplicate keybinds (same submap + mods + key + flags) and core navigation binds exist.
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

local required_nav_sigs = {
	"|SUPER|space|", "|SUPER|escape|", "|SHIFT+SUPER|escape|", "|SUPER|grave|",
	"|SUPER|h|", "|SUPER|j|", "|SUPER|k|", "|SUPER|l|",
	"|SHIFT+SUPER|h|", "|SHIFT+SUPER|j|", "|SHIFT+SUPER|k|", "|SHIFT+SUPER|l|",
}
for i = 1, 9 do
	table.insert(required_nav_sigs, "|SUPER|" .. i .. "|")
	table.insert(required_nav_sigs, "|SHIFT+SUPER|" .. i .. "|")
end
for _, sig in ipairs(required_nav_sigs) do
	if not seen_binds[sig] then
		table.insert(findings, "missing promised navigation keybind: " .. sig)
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

if mode == "--load-only" then
	print(string.format("hyprland.lua ok: %d binds, %d window rules, %d configs", #state.binds, #state.window_rules, #state.configs))
	os.exit(0)
end

-- Check hyprland.util helpers under rotated monitor and nil API returns.
local util = require("hyprland.util")
local rw, rh = util.logical_size({ width = 1920, height = 1080, scale = 1.5, transform = 1 })
if rw ~= 720 or rh ~= 1280 then
	die(string.format("util.logical_size rotated mismatch: got %s x %s", tostring(rw), tostring(rh)))
end
local fw, fh = util.logical_size({ width = 2560, height = 1440, scale = 1.5, transform = 0 })
if fw ~= 1707 or fh ~= 960 then
	die(string.format("util.logical_size fractional rounding mismatch: got %s x %s", tostring(fw), tostring(fh)))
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
		monitor_rules = {},
		timers = {},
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
		monitor = function(spec)
			table.insert(f.monitor_rules, spec)
		end,
		config = function(tbl)
			table.insert(f.applied_configs, tbl)
		end,
		get_config = function(k)
			return f.configs[k] ~= nil and f.configs[k] or false
		end,
		timer = function(fn, opts)
			local t = _G.hl.timer(fn, opts)
			table.insert(f.timers, t)
			return t
		end,
		get_monitors = function() return f.monitors end,
		get_monitor = function(name)
			for _, m in ipairs(f.monitors) do
				if m.name == name or (m.description and "desc:" .. m.description == name) then return m end
			end
			return nil
		end,
		get_workspaces = function()
			local out = {}
			for i, ws in ipairs(f.workspaces) do out[i] = ws end
			return out
		end,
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
				if a.direction == nil and a.monitor == nil and a.workspace == nil and a.window == nil and not a.urgent_or_last and not a.last then
					error("hl.focus: unrecognized arguments (all selectors nil)")
				end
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
				if a.action ~= nil and a.action ~= "enable" and a.action ~= "disable" and a.action ~= "on" and a.action ~= "off" and a.action ~= "toggle" then
					error("hl.window.float: invalid toggle action '" .. tostring(a.action) .. "' (Hyprland only accepts enable/disable/on/off/toggle)")
				end
				a.window.floating = (a.action == "enable" or a.action == "on")
				f.floated[a.window.address] = a.action
			elseif cmd.kind == "window.resize" and a.window then
				a.window.size = { x = a.x, y = a.y }
				f.resized[a.window.address] = { x = a.x, y = a.y }
			elseif cmd.kind == "window.move" and a.window then
				if a.silent ~= nil then
					error("hl.window.move: unknown field 'silent' (Hyprland uses 'follow = false')")
				end
				if a.x and a.y then
					a.window.at = { x = a.x, y = a.y }
					f.moved_win[a.window.address] = { x = a.x, y = a.y }
				elseif a.workspace then
					f.moved_win[a.window.address] = { workspace = a.workspace, follow = a.follow }
				end
			end
		end,
	}
	return f
end

local ws_mod = require("hyprland.workspaces")

if mode == "--bench" then
	local budget_ms = tonumber(arg[3]) or 20
	local specials_mod = require("hyprland.specials")
	local edp = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, focused = true, enabled = true }
	local ext = { id = 1, name = "DP-1", x = 1920, y = 0, width = 2560, height = 1440, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, focused = false, enabled = true }
	local ws1 = { id = 1, name = "1", monitor = edp, windows = 1, special = false, visible = true }
	local ws2 = { id = 2, name = "2", monitor = edp, windows = 1, special = false, visible = false }
	local ws3 = { id = 3, name = "3", monitor = ext, windows = 1, special = false, visible = true }
	edp.active_workspace, ext.active_workspace = ws1, ws3
	local w1 = { address = "0x1", workspace = ws1, monitor = edp, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 10, y = 40 }, size = { x = 1900, y = 1030 } }
	local w3 = { address = "0x3", workspace = ws3, monitor = ext, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 1930, y = 40 }, size = { x = 2540, y = 1390 } }
	local fake = make_fake_hl({
		monitors = { edp, ext },
		workspaces = { ws1, ws2, ws3 },
		windows = { w1, w3 },
		active_ws = ws1,
		active_win = w1,
	})
	local eng = ws_mod.create({ hl = fake.hl })
	local t_nav = os.clock()
	eng.focus("right")
	eng.focus("right")
	eng.focus("left")
	eng.step("right")
	eng.focus_nth(1)
	eng.send_nth(2)
	eng.throw("right")
	eng.compact()
	specials_mod.toggle("messages")
	local nav_ms = (os.clock() - t_nav) * 1000
	local total_ms = load_ms + nav_ms
	if total_ms >= budget_ms then
		die(string.format("latency budget exceeded: load=%.2fms nav=%.2fms total=%.2fms >= %.2fms", load_ms, nav_ms, total_ms, budget_ms))
	end
	print(string.format("hyprland perf ok: load=%.2fms nav=%.2fms total=%.2fms (< %.0fms)", load_ms, nav_ms, total_ms, budget_ms))
	os.exit(0)
end

-- 1. toggle_floating toggles only the focused window (~84% centered); clamp_floating bounds oversized windows.
do
	local mon = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, reserved = { top = 30, right = 0, bottom = 0, left = 0 }, focused = true }
	local ws1 = { id = 1, name = "1", monitor = mon, windows = 3, special = false }
	local w1 = { address = "0x1", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 0, y = 0 }, size = { x = 1920, y = 1050 } }
	local w2 = { address = "0x2", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = false, floating = false, fullscreen = 0, at = { x = 50, y = 50 }, size = { x = 800, y = 600 } }
	local w3 = { address = "0x3", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = true, floating = true, fullscreen = 0, at = { x = 10, y = 10 }, size = { x = 300, y = 200 } }
	local fake = make_fake_hl({
		monitors = { mon },
		workspaces = { ws1 },
		active_ws = ws1,
		active_win = w1,
		configs = { ["general.gaps_out"] = { top = 4, right = 0, bottom = 0, left = 0 }, ["general.border_size"] = 2 },
		windows = { w1, w2, w3 },
	})
	local eng = ws_mod.create({ hl = fake.hl })
	eng.toggle_floating()
	if fake.floated["0x1"] ~= "enable" or fake.floated["0x2"] ~= nil or fake.floated["0x3"] ~= nil then
		die("toggle_floating did not float only the focused window")
	end
	if not fake.resized["0x1"] or fake.resized["0x1"].x ~= 1609 or fake.resized["0x1"].y ~= 875 then
		die("toggle_floating did not resize newly floated window to ~84% of usable area")
	end
	if not fake.moved_win["0x1"] or fake.moved_win["0x1"].x ~= 155 or fake.moved_win["0x1"].y ~= 119 then
		die("toggle_floating did not center newly floated window in usable area")
	end
	fake.floated = {}
	eng.toggle_floating()
	if fake.floated["0x1"] ~= "disable" or fake.floated["0x2"] ~= nil or fake.floated["0x3"] ~= nil then
		die("second toggle_floating did not tile focused window back")
	end
	-- Pinned focused window is untouched.
	fake.active_win = w3
	fake.floated = {}
	eng.toggle_floating()
	if fake.floated["0x3"] ~= nil then
		die("toggle_floating modified a pinned window")
	end
	-- clamp_floating shrinks oversized floating windows below the bar.
	local big = { address = "0x4", workspace = ws1, monitor = mon, mapped = true, hidden = false, pinned = false, floating = true, fullscreen = 0, at = { x = 0, y = 0 }, size = { x = 2200, y = 1200 } }
	eng.clamp_floating(big, mon)
	if not fake.resized["0x4"] or fake.resized["0x4"].x ~= 1916 or fake.resized["0x4"].y ~= 1042 then
		die("clamp_floating did not shrink oversized window to usable area")
	end
	if not fake.moved_win["0x4"] or fake.moved_win["0x4"].x ~= 2 or fake.moved_win["0x4"].y ~= 36 then
		die("clamp_floating did not keep floating window below bar")
	end
end

-- 1b. Orphaned workspace (monitor == nil after unplug) is adopted onto a live monitor before focus_nth.
do
	local mon = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = true }
	local ws2 = { id = 2, name = "2", monitor = mon, windows = 1, special = false }
	local ws3 = { id = 3, name = "3", monitor = nil, windows = 1, special = false }
	local fake = make_fake_hl({
		monitors = { mon },
		workspaces = { ws2, ws3 },
		active_ws = ws2,
		windows = {},
	})
	local eng = ws_mod.create({ hl = fake.hl })
	eng.focus_nth(2)
	if fake.moved_ws[3] ~= "eDP-1" then
		die("focus_nth did not adopt orphaned workspace 3 onto live monitor eDP-1")
	end
	-- 1c. focus_nth allocates a new workspace past the end; send_nth moves the focused window.
	local w_focus = { address = "0xf1", workspace = ws2, monitor = mon, mapped = true, floating = false }
	fake.windows = { w_focus }
	fake.active_win = w_focus
	fake.moved_win = {}
	eng.send_nth(1)
	if not fake.moved_win["0xf1"] or fake.moved_win["0xf1"].workspace ~= ws2.id then
		die("send_nth(1) did not move active window to first workspace")
	end
	eng.focus_nth(9)
	local last_focus = fake.focus_calls[#fake.focus_calls]
	if not last_focus or last_focus.workspace ~= 4 then
		die("focus_nth(9) past end of row did not allocate next workspace id 4")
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

-- 3b. Lid close and orphan adoption survive Hyprland expiring empty workspaces mid-loop
--     (expired HL.Workspace userdata returns nil for every field, including special/windows/id)
--     and synchronous workspace.move_to_monitor -> compact() re-entry.
do
	local function wrap_ws(data)
		return setmetatable({ _data = data, _expired = false }, {
			__index = function(self, k)
				if self._expired then return nil end
				return self._data[k]
			end,
			__newindex = function(self, k, v)
				if k == "_expired" then rawset(self, k, v) else self._data[k] = v end
			end,
		})
	end
	local function expire_empty(fake_hl, ws)
		if ws and ws._data and ws._data.windows == 0 then
			ws._expired = true
			for i, item in ipairs(fake_hl.workspaces) do
				if item == ws then
					table.remove(fake_hl.workspaces, i)
					break
				end
			end
		end
	end

	-- Case A: eDP-1 has 2 occupied workspaces; DP-5 has an empty workspace that expires
	--         when the first workspace moves onto DP-5, and move_to_monitor fires compact().
	local ws_edp1 = wrap_ws({ id = 1, name = "1", windows = 1, special = false })
	local ws_dp5_empty = wrap_ws({ id = 2, name = "2", windows = 0, special = false })
	local ws_dp6 = wrap_ws({ id = 3, name = "3", windows = 1, special = false })
	local ws_edp2 = wrap_ws({ id = 4, name = "4", windows = 1, special = false })
	local ws_edp_ghost = wrap_ws({ id = 5, name = "5", windows = 0, special = false })
	local edp = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = true, active_workspace = ws_edp1 }
	local dp5 = { id = 1, name = "DP-5", x = 1920, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = false, active_workspace = ws_dp5_empty }
	local dp6 = { id = 2, name = "DP-6", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = false, active_workspace = ws_dp6 }
	ws_edp1.monitor, ws_dp5_empty.monitor, ws_dp6.monitor, ws_edp2.monitor, ws_edp_ghost.monitor = edp, dp5, dp6, edp, edp
	local eng_a
	local fake_a
	local ghost_added = false
	fake_a = make_fake_hl({
		monitors = { edp, dp5, dp6 },
		workspaces = { ws_edp1, ws_dp5_empty, ws_dp6, ws_edp2 },
		active_ws = ws_edp1,
		on_ws_move = function(moved_ws, target_m)
			if target_m == dp5 and moved_ws ~= ws_dp5_empty then
				expire_empty(fake_a, ws_dp5_empty)
			end
			if not ghost_added then
				ghost_added = true
				table.insert(fake_a.workspaces, ws_edp_ghost)
			end
			if eng_a then eng_a.compact() end
		end,
	})
	eng_a = ws_mod.create({ hl = fake_a.hl, machine = { laptop = { output = "eDP-1" }, monitors = {} } })
	eng_a.place(true)
	if ws_edp1.monitor ~= dp5 or ws_edp2.monitor ~= dp5 then
		die("place(true) did not move both occupied eDP-1 workspaces to DP-5 when DP-5's empty workspace expired")
	end
	if ws_edp_ghost.id ~= eng_a.PARKED_WS or fake_a.dpms["eDP-1"] ~= "off" then
		die("place(true) did not finish parking eDP-1 ghost workspace and turning DPMS off")
	end

	-- Case B: DP-5 was focused on an empty workspace (`prev_ws`) that expires during lid close.
	local ws_b_prev = wrap_ws({ id = 1, name = "1", windows = 0, special = false })
	local ws_b_edp = wrap_ws({ id = 2, name = "2", windows = 1, special = false })
	local edp_b = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = false, active_workspace = ws_b_edp }
	local dp5_b = { id = 1, name = "DP-5", x = 1920, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = true, active_workspace = ws_b_prev }
	ws_b_prev.monitor, ws_b_edp.monitor = dp5_b, edp_b
	local fake_b
	fake_b = make_fake_hl({
		monitors = { edp_b, dp5_b },
		workspaces = { ws_b_prev, ws_b_edp },
		active_ws = ws_b_prev,
		on_ws_move = function()
			expire_empty(fake_b, ws_b_prev)
		end,
	})
	local eng_b = ws_mod.create({ hl = fake_b.hl, machine = { laptop = { output = "eDP-1" }, monitors = {} } })
	eng_b.place(true)
	if ws_b_edp.monitor ~= dp5_b or fake_b.dpms["eDP-1"] ~= "off" then
		die("place(true) failed when focused external empty prev_ws expired")
	end

	-- Case C: adopt_orphans() skips target's empty workspace if it expires mid-loop.
	local ws_c_orphan = wrap_ws({ id = 3, name = "3", windows = 1, special = false })
	local ws_c_empty = wrap_ws({ id = 1, name = "1", windows = 0, special = false })
	local mon_c = { id = 0, name = "eDP-1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, focused = true, active_workspace = ws_c_empty }
	ws_c_empty.monitor = mon_c
	local fake_c
	fake_c = make_fake_hl({
		monitors = { mon_c },
		workspaces = { ws_c_orphan, ws_c_empty },
		active_ws = ws_c_empty,
		on_ws_move = function()
			expire_empty(fake_c, ws_c_empty)
		end,
	})
	local eng_c = ws_mod.create({ hl = fake_c.hl })
	eng_c.adopt_orphans()
	for _, cmd in ipairs(fake_c.dispatches) do
		if cmd.kind == "workspace.move" and cmd.args[1].workspace == nil then
			die("adopt_orphans() dispatched workspace.move with nil workspace for expired empty workspace")
		end
	end
end

-- 3c. displays.lua positions are scoped per monitor set, overlapping positions are rejected,
--     and the parked lid_watch timer wakes eDP-1 even if libinput drops switch:off:Lid Switch.
do
	local panel = "desc:Panel A"
	local desk_a = "desc:Monitor A"
	local desk_b1 = "desc:Monitor B1"
	local desk_b2 = "desc:Monitor B2"
	local machine_cfg = {
		laptop = { output = panel },
		monitors = {
			{ output = desk_a, position = "0x0", laptop = "320x1440" },
			{ output = desk_b1, position = "0x0", laptop = "-1920x0" },
			{ output = desk_b2, position = "1920x0" },
		},
	}

	-- A: Stale legacy flat displays.lua saved on desk A must NOT override laptop position
	--    onto DP-6 (0x0) when plugged into desk B's dual monitors.
	local edp = { id = 0, name = "eDP-1", description = "Panel A", x = -20000, y = -20000, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true, dpms_status = false }
	local dp6 = { id = 2, name = "DP-6", description = "Monitor B1", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true, dpms_status = true }
	local dp5 = { id = 1, name = "DP-5", description = "Monitor B2", x = 1920, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true, dpms_status = true }
	local lid_state = true
	local fake = make_fake_hl({ monitors = { edp, dp5, dp6 }, workspaces = {} })
	local eng = ws_mod.create({
		hl = fake.hl,
		machine = machine_cfg,
		lid_closed = function() return lid_state end,
		load_displays = function()
			return {
				[panel] = { position = "0x360" },
				[desk_a] = { position = "1920x0" },
			}
		end,
	})
	eng.init_rules()
	eng.place(true)
	local lid_watch = fake.timers[1]
	if not lid_watch or not lid_watch.enabled then
		die("lid_watch timer was not enabled while panel was parked")
	end
	lid_state = false
	fake.monitor_rules = {}
	fake.dpms = {}
	lid_watch.fn()
	if eng.is_parked() ~= nil or fake.dpms["eDP-1"] ~= "on" or lid_watch.enabled then
		die("lid_watch did not wake parked panel and disarm itself when ACPI lid opened")
	end
	local panel_pos = nil
	for _, r in ipairs(fake.monitor_rules) do
		if r.output == panel then panel_pos = r.position end
	end
	if panel_pos ~= "-1920x0" then
		die("stale displays.lua leaked across desks: expected eDP-1 at -1920x0, got " .. tostring(panel_pos))
	end

	-- B: Keyed layout matching the connected monitor set (panel + desk_a) applies both positions cleanly.
	local edp_i = { id = 0, name = "eDP-1", description = "Panel A", x = -20000, y = -20000, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true }
	local mon_i = { id = 1, name = "DP-3", description = "Monitor A", x = 0, y = 0, width = 2560, height = 1440, scale = 1, transform = 0, enabled = true }
	local fake_i = make_fake_hl({ monitors = { edp_i, mon_i }, workspaces = {} })
	local eng_i = ws_mod.create({
		hl = fake_i.hl,
		machine = machine_cfg,
		load_displays = function()
			return {
				["layout:" .. desk_a .. "|" .. panel] = { [panel] = "0x360", [desk_a] = "1920x0" },
			}
		end,
	})
	eng_i.place(false)
	local pos_by_out = {}
	for _, r in ipairs(fake_i.monitor_rules) do
		pos_by_out[r.output] = r.position
	end
	if pos_by_out[panel] ~= "0x360" or pos_by_out[desk_a] ~= "1920x0" then
		die(string.format("matching keyed layout not applied: panel=%s desk_a=%s", tostring(pos_by_out[panel]), tostring(pos_by_out[desk_a])))
	end

	-- B2: init_rules validates saved layouts using planned (saved) scale instead of pre-rule scale=1.0.
	local ext_l = { id = 1, name = "DP-8", description = "Desk L", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true }
	local ext_r = { id = 2, name = "DP-7", description = "Desk R", x = 1920, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, enabled = true }
	local fake_sc = make_fake_hl({ monitors = { ext_l, ext_r }, workspaces = {} })
	local eng_sc = ws_mod.create({
		hl = fake_sc.hl,
		machine = machine_cfg,
		load_displays = function()
			return {
				["desc:Desk L"] = { scale = 0.9 },
				["desc:Desk R"] = { scale = 0.9 },
				["layout:desc:Desk L|desc:Desk R"] = { ["desc:Desk L"] = "0x0", ["desc:Desk R"] = "2133x0" },
			}
		end,
	})
	eng_sc.init_rules()
	local sc_pos = {}
	for _, r in ipairs(fake_sc.monitor_rules) do
		sc_pos[r.output] = r.position
	end
	if sc_pos["desc:Desk L"] ~= "0x0" or sc_pos["desc:Desk R"] ~= "2133x0" then
		die(string.format("init_rules dropped scaled layout: L=%s R=%s", tostring(sc_pos["desc:Desk L"]), tostring(sc_pos["desc:Desk R"])))
	end

	-- C: Hard overlap guard rejects even a matching layout if it overlaps a peer monitor.
	local fake_ov = make_fake_hl({ monitors = { edp, dp6 }, workspaces = {} })
	local eng_ov = ws_mod.create({
		hl = fake_ov.hl,
		machine = machine_cfg,
		load_displays = function()
			return {
				["layout:" .. desk_b1 .. "|" .. panel] = { [panel] = "0x360", [desk_b1] = "0x0" },
			}
		end,
	})
	eng_ov.place(false)
	local ov_panel = nil
	for _, r in ipairs(fake_ov.monitor_rules) do
		if r.output == panel then ov_panel = r.position end
	end
	if ov_panel ~= "-1920x0" then
		die("overlap guard did not reject overlapping layout position 0x360, got " .. tostring(ov_panel))
	end

	-- D: Gap guard rejects disconnected/gapped layouts (both displays.lua and local.lua fallback).
	local fake_gap = make_fake_hl({ monitors = { edp, dp6 }, workspaces = {} })
	local eng_gap = ws_mod.create({
		hl = fake_gap.hl,
		machine = machine_cfg,
		load_displays = function()
			return {
				["layout:" .. desk_b1 .. "|" .. panel] = { [panel] = "-2500x0", [desk_b1] = "0x0" },
			}
		end,
	})
	eng_gap.place(false)
	local gap_panel = nil
	for _, r in ipairs(fake_gap.monitor_rules) do
		if r.output == panel then gap_panel = r.position end
	end
	if gap_panel ~= "-1920x0" then
		die("gap guard did not reject gapped layout position -2500x0, got " .. tostring(gap_panel))
	end

	local fake_bad_local = make_fake_hl({ monitors = { edp, dp6 }, workspaces = {} })
	local eng_bad_local = ws_mod.create({
		hl = fake_bad_local.hl,
		machine = {
			laptop = { output = panel },
			monitors = { { output = desk_b1, position = "0x0", laptop = "-3000x0" } },
		},
	})
	eng_bad_local.place(false)
	local bad_local_panel = nil
	for _, r in ipairs(fake_bad_local.monitor_rules) do
		if r.output == panel then bad_local_panel = r.position end
	end
	if bad_local_panel ~= "auto" then
		die("gap guard did not fall back to 'auto' when local.lua had a gap, got " .. tostring(bad_local_panel))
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

-- 6. step() stays on the requested monitor and allocates a new workspace on it (never jumps monitors).
do
	local m1 = { id = 0, name = "eDP-1", x = 910, y = 1080, width = 1920, height = 1080, scale = 1, transform = 0 }
	local m2 = { id = 1, name = "DP-6", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local ws1 = { id = 1, name = "1", monitor = m1, windows = 1, special = false }
	local ws2 = { id = 2, name = "2", monitor = m1, windows = 1, special = false }
	local ws3 = { id = 3, name = "3", monitor = m2, windows = 1, special = false }
	m1.active_workspace, m2.active_workspace = ws1, ws3
	local fake = make_fake_hl({ monitors = { m1, m2 }, workspaces = { ws1, ws2, ws3 }, active_ws = ws1 })
	local eng = ws_mod.create({ hl = fake.hl })
	eng.step("right")
	if fake.active_ws ~= ws2 then
		die("step('right') did not focus next workspace on same monitor")
	end
	eng.step("right")
	local last_focus = fake.focus_calls[#fake.focus_calls]
	if not last_focus or last_focus.workspace ~= 4 then
		die("step('right') past end of monitor's workspaces jumped monitors instead of allocating id 4")
	end
	-- Scrolling an unfocused monitor's bar stays on that monitor and allocates a workspace on it.
	eng.step("right", "DP-6")
	local mon_focus = fake.focus_calls[#fake.focus_calls - 1]
	local ws_focus = fake.focus_calls[#fake.focus_calls]
	if not mon_focus or mon_focus.monitor ~= "DP-6" or not ws_focus or ws_focus.workspace ~= 4 then
		die("step('right', 'DP-6') did not allocate a new workspace on DP-6")
	end
end

-- 7. 2D arrangement-aware focus() and throw() across T-shaped 3-monitor layout:
--    DP-6 (0,0) + DP-5 (1920,0) above eDP-1 (910,1080).
do
	local edp = { id = 0, name = "eDP-1", x = 910, y = 1080, width = 1920, height = 1080, scale = 1, transform = 0 }
	local dp6 = { id = 2, name = "DP-6", x = 0, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local dp5 = { id = 1, name = "DP-5", x = 1920, y = 0, width = 1920, height = 1080, scale = 1, transform = 0 }
	local ws_edp = { id = 1, name = "1", monitor = edp, windows = 1, special = false, visible = true }
	local ws_dp6_a = { id = 2, name = "2", monitor = dp6, windows = 1, special = false, visible = true }
	local ws_dp6_b = { id = 3, name = "3", monitor = dp6, windows = 1, special = false, visible = false }
	local ws_dp5 = { id = 4, name = "4", monitor = dp5, windows = 1, special = false, visible = true }
	edp.active_workspace, dp6.active_workspace, dp5.active_workspace = ws_edp, ws_dp6_a, ws_dp5
	local w_edp_left = { address = "0xe1", workspace = ws_edp, monitor = edp, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 1000, y = 1120 }, size = { x = 800, y = 900 } }
	local w_edp_right = { address = "0xe2", workspace = ws_edp, monitor = edp, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 2000, y = 1120 }, size = { x = 800, y = 900 } }
	local w_dp6 = { address = "0x61", workspace = ws_dp6_a, monitor = dp6, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 10, y = 40 }, size = { x = 1900, y = 1030 } }
	local w_dp5 = { address = "0x51", workspace = ws_dp5, monitor = dp5, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 1930, y = 40 }, size = { x = 1900, y = 1030 } }
	local fake = make_fake_hl({
		monitors = { edp, dp5, dp6 },
		workspaces = { ws_edp, ws_dp6_a, ws_dp6_b, ws_dp5 },
		windows = { w_edp_left, w_dp6, w_dp5 },
		active_ws = ws_edp,
		active_win = w_edp_left,
	})
	local eng = ws_mod.create({ hl = fake.hl })
	-- Up from left half of eDP-1 goes to DP-6.
	eng.focus("up")
	if fake.active_ws ~= ws_dp6_a then
		die("focus('up') from left half of eDP-1 did not focus DP-6")
	end
	-- Right on DP-6 walks its own ws_dp6_b before crossing to DP-5.
	fake.active_win = w_dp6
	eng.focus("right")
	if fake.active_ws ~= ws_dp6_b then
		die("focus('right') on DP-6 skipped its second workspace")
	end
	-- Right from DP-6's last workspace crosses to DP-5.
	fake.active_win = nil
	eng.focus("right")
	if fake.active_ws ~= ws_dp5 then
		die("focus('right') at edge of DP-6 did not cross to DP-5")
	end
	-- Down from DP-5 goes to eDP-1.
	fake.active_win = w_dp5
	eng.focus("down")
	if fake.active_ws ~= ws_edp then
		die("focus('down') from DP-5 did not focus eDP-1")
	end
	-- Up from right half of eDP-1 goes to DP-5.
	fake.windows = { w_edp_right, w_dp6, w_dp5 }
	fake.active_win = w_edp_right
	eng.focus("up")
	if fake.active_ws ~= ws_dp5 then
		die("focus('up') from right half of eDP-1 did not focus DP-5")
	end
	-- Throw up from left half of eDP-1 moves window to DP-6's active workspace (ws_dp6_b).
	fake.windows = { w_edp_left, w_dp6, w_dp5 }
	fake.active_ws = ws_edp
	fake.active_win = w_edp_left
	eng.throw("up")
	if not fake.moved_win["0xe1"] or fake.moved_win["0xe1"].workspace ~= ws_dp6_b.id then
		die("throw('up') from eDP-1 did not move window to DP-6's active workspace")
	end

	-- Disabled monitor (`enabled = false`, the real HL.Monitor field) is ignored by neighbor_monitor,
	-- and carry() uses `follow = false` (not ignored `silent = true`).
	local dp_off = { id = 3, name = "DP-7", x = 3840, y = 0, width = 1920, height = 1080, scale = 1, transform = 0, enabled = false }
	local ws_dp5_b = { id = 5, name = "5", monitor = dp5, windows = 1, special = false }
	local w_dp5_b = { address = "0x52", workspace = ws_dp5, monitor = dp5, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 2000, y = 40 }, size = { x = 800, y = 900 } }
	local fake_off = make_fake_hl({
		monitors = { dp5, dp_off },
		workspaces = { ws_dp5, ws_dp5_b },
		windows = { w_dp5, w_dp5_b },
		active_ws = ws_dp5,
		active_win = w_dp5,
	})
	ws_dp5.windows = 2
	local eng_off = ws_mod.create({ hl = fake_off.hl })
	eng_off.focus("right")
	if fake_off.active_ws ~= ws_dp5_b then
		die("focus('right') did not stay on DP-5's own workspaces")
	end
	eng_off.carry(w_dp5, "right")
	if not fake_off.moved_win["0x51"] or fake_off.moved_win["0x51"].follow ~= false then
		die("carry() did not pass follow = false to hl.dsp.window.move")
	end
	-- Cross-monitor and cross-workspace focus() delegates window focus to Hyprland
	-- (matching focus_nth / step) instead of overriding onto the entry-edge window.
	local w_dp6_left = { address = "0x6a", workspace = ws_dp6_a, monitor = dp6, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 10, y = 40 }, size = { x = 940, y = 1030 } }
	local w_dp6_right = { address = "0x6b", workspace = ws_dp6_a, monitor = dp6, mapped = true, hidden = false, floating = false, fullscreen = 0, at = { x = 960, y = 40 }, size = { x = 940, y = 1030 } }
	dp6.active_workspace = ws_dp6_a
	local fake_preserve = make_fake_hl({
		monitors = { edp, dp6 },
		workspaces = { ws_edp, ws_dp6_a, ws_dp6_b },
		windows = { w_edp_left, w_dp6_left, w_dp6_right },
		active_ws = ws_edp,
		active_win = w_edp_left,
	})
	local eng_preserve = ws_mod.create({ hl = fake_preserve.hl })
	eng_preserve.focus("up")
	if #fake_preserve.focus_calls ~= 1 or fake_preserve.focus_calls[1].workspace ~= ws_dp6_a.id then
		die("focus('up') across monitors overrode window focus instead of focusing workspace only")
	end
	fake_preserve.focus_calls = {}
	fake_preserve.active_ws = ws_dp6_b
	fake_preserve.active_win = nil
	eng_preserve.focus("left")
	if #fake_preserve.focus_calls ~= 1 or fake_preserve.focus_calls[1].workspace ~= ws_dp6_a.id then
		die("focus('left') across workspaces overrode window focus instead of focusing workspace only")
	end
end

-- 8. util.focus_app prefers non-special window whose title matches the hint.
do
	local focused = nil
	local orig_get_windows = _G.hl.get_windows
	local orig_dispatch = _G.hl.dispatch
	local ws_norm = { id = 4, name = "4", special = false }
	local ws_spec = { id = -99, name = "special:calendar", special = true }
	local w_other = { address = "0x1", class = "browser", title = "Docs - Browser", workspace = ws_norm, focus_history_id = 0 }
	local w_target = { address = "0x2", class = "browser", title = "Chat - Browser", workspace = ws_norm, focus_history_id = 2 }
	local w_spec = { address = "0x3", class = "browser", title = "Chat Special", workspace = ws_spec, focus_history_id = 1 }
	_G.hl.get_windows = function() return { w_other, w_target, w_spec } end
	_G.hl.dispatch = function(cmd)
		if type(cmd) == "table" and cmd.kind == "focus" and type(cmd.args[1]) == "table" then
			focused = cmd.args[1].window
		end
	end
	util.focus_app("browser", "Chat")
	_G.hl.get_windows = orig_get_windows
	_G.hl.dispatch = orig_dispatch
	if focused ~= w_target then
		die("util.focus_app did not prefer non-special window matching title hint")
	end
end

-- 8b. util.focus_pid picks the non-special window matching PID and title hint.
do
	local focused = nil
	local orig_get_windows = _G.hl.get_windows
	local orig_get_layers = _G.hl.get_layers
	local orig_dispatch = _G.hl.dispatch
	local ws_norm = { id = 4, name = "4", special = false }
	local w_other = { address = "0x1", class = "ardia", title = "Docs", pid = 200, workspace = ws_norm, focus_history_id = 0 }
	local w_pwa = { address = "0x4", class = "chrome-youtube.com__-Default", title = "Track - YouTube", pid = 200, workspace = ws_norm, focus_history_id = 2 }
	_G.hl.get_windows = function() return { w_other, w_pwa } end
	_G.hl.get_layers = function() return {} end
	_G.hl.dispatch = function(cmd)
		if type(cmd) == "table" and cmd.kind == "focus" and type(cmd.args[1]) == "table" then
			focused = cmd.args[1].window
		end
	end
	util.focus_pid("200", "Track")
	_G.hl.get_windows = orig_get_windows
	_G.hl.get_layers = orig_get_layers
	_G.hl.dispatch = orig_dispatch
	if focused ~= "address:0x4" then
		die("util.focus_pid did not focus the matching PID/title window, got " .. tostring(focused))
	end
end

-- Toggling a special workspace whose app window was moved onto a regular workspace focuses it.
do
	local specials_mod = require("hyprland.specials")
	local orig_get_windows = _G.hl.get_windows
	local orig_get_special = _G.hl.get_active_special_workspace
	local orig_get_layers = _G.hl.get_layers
	local orig_dispatch = _G.hl.dispatch
	local orig_list_ai = specials_mod.list.ai

	specials_mod.list.ai = { id = "ai", key = "A", desc = "AI", exe = "app-a", class = "com\\.example\\.AppA" }
	local regular_ws = { id = 2, name = "2", special = false }
	local moved_win = { address = "0xdead", class = "com.example.AppA", title = "AppA", mapped = true, workspace = regular_ws }
	local recorded = {}

	_G.hl.get_windows = function(opts)
		if type(opts) == "table" and opts.workspace == "special:ai" then
			return {}
		end
		return { moved_win }
	end
	_G.hl.get_active_special_workspace = function()
		return { name = "special:music", special = true }
	end
	_G.hl.get_layers = function() return {} end
	_G.hl.dispatch = function(cmd) table.insert(recorded, cmd) end

	specials_mod.toggle("ai")

	specials_mod.list.ai = orig_list_ai
	_G.hl.get_windows = orig_get_windows
	_G.hl.get_active_special_workspace = orig_get_special
	_G.hl.get_layers = orig_get_layers
	_G.hl.dispatch = orig_dispatch

	if #recorded ~= 2 or recorded[1].kind ~= "workspace.toggle_special" or recorded[1].args[1] ~= "music"
		or recorded[2].kind ~= "focus" or recorded[2].args[1].window ~= moved_win then
		die("specials.toggle did not hide open special and focus moved regular window")
	end
end

-- Regression test (HAL-120): cold-starting a Chromium/Ardia webapp special must keep
-- restored main browser windows off the special workspace (at w[0] and during the
-- startup race), while leaving the matching webapp window, floating dialogs, and
-- class-less terminal specials untouched.
do
	local specials_mod = require("hyprland.specials")
	local orig_dispatch = _G.hl.dispatch
	local orig_timer = _G.hl.timer
	local orig_exec = _G.hl.exec_cmd
	local orig_get_windows = _G.hl.get_windows
	local orig_get_active_ws = _G.hl.get_active_workspace
	local orig_tasks = specials_mod.list.tasks
	local orig_activity = specials_mod.list.activity

	specials_mod.list.tasks = {
		id = "tasks",
		key = "T",
		desc = "Tasks",
		exe = "webapp chromium ardia https://tasks.example.ts.net",
		class = ".*-tasks\\.example\\.ts\\.net_.*",
	}
	specials_mod.list.activity = {
		id = "activity",
		key = "R",
		desc = "Activity Monitor",
		exe = "ghostty +new-window -e btop",
	}

	local regular_ws = { id = 3, name = "3", special = false, windows = 0 }
	local mon = { id = 0, name = "eDP-1", active_workspace = regular_ws }
	regular_ws.monitor = mon
	local tasks_ws = { id = -98, name = "special:tasks", special = true, is_empty = true, monitor = mon }
	local activity_ws = { id = -97, name = "special:activity", special = true, is_empty = true, monitor = mon }
	mon.active_special_workspace = tasks_ws

	local recorded, timers = {}, {}
	_G.hl.dispatch = function(cmd) table.insert(recorded, cmd) end
	_G.hl.exec_cmd = function() end
	_G.hl.get_windows = function() return {} end
	_G.hl.get_active_workspace = function() return regular_ws end
	_G.hl.timer = function(fn, opts)
		local t = orig_timer(fn, opts)
		table.insert(timers, t)
		return t
	end

	local function fire(ev, payload)
		for _, fn in ipairs(state.events[ev] or {}) do
			fn(payload)
		end
	end

	-- (a) Restored main browser window landing on special:tasks at w[0] moves silently to workspace 3.
	local restored_browser = {
		address = "0x101",
		class = "ardia",
		title = "Ardia",
		floating = false,
		mapped = true,
		workspace = tasks_ws,
		monitor = mon,
	}
	fire("window.open", restored_browser)
	if #recorded ~= 1 or recorded[1].kind ~= "window.move"
		or recorded[1].args[1].workspace ~= 3
		or recorded[1].args[1].window ~= restored_browser
		or recorded[1].args[1].follow ~= false then
		die("HAL-120: restored browser window on special:tasks was not moved silently to regular workspace 3")
	end

	-- (b) Matching webapp window stays on special:tasks.
	recorded = {}
	fire("window.open", {
		address = "0x102",
		class = "chrome-tasks.example.ts.net__-Default",
		title = "Tasks",
		floating = false,
		mapped = true,
		workspace = tasks_ws,
		monitor = mon,
	})
	if #recorded ~= 0 then
		die("HAL-120: matching webapp window was wrongly moved off special:tasks")
	end

	-- (c) Floating dialog on special:tasks stays untouched.
	recorded = {}
	fire("window.open", {
		address = "0x103",
		class = "ardia",
		title = "Open File",
		floating = true,
		mapped = true,
		workspace = tasks_ws,
		monitor = mon,
	})
	if #recorded ~= 0 then
		die("HAL-120: floating dialog on special:tasks was wrongly moved")
	end

	-- (d) Terminal special without app.class stays on special:activity at w[0].
	recorded = {}
	fire("window.open", {
		address = "0x104",
		class = "com.mitchellh.ghostty",
		title = "btop",
		floating = false,
		mapped = true,
		workspace = activity_ws,
		monitor = mon,
	})
	if #recorded ~= 0 then
		die("HAL-120: class-less terminal special window was wrongly moved off special:activity")
	end

	-- (e) Startup race: during cold-start launch of special:tasks, a +under-special window
	--     must not dismiss special:tasks; once launch settles, +under-special dismisses as usual.
	recorded, timers = {}, {}
	fire("workspace.created", tasks_ws)
	local launch_timer = timers[#timers]
	local raced_browser = {
		address = "0x105",
		class = "ardia",
		floating = false,
		mapped = true,
		workspace = regular_ws,
		monitor = mon,
		tags = { "under-special" },
	}
	local timers_before = #timers
	fire("window.open_early", raced_browser)
	if #timers ~= timers_before then
		die("HAL-120: restored browser window during cold-start launch scheduled special dismissal")
	end
	if launch_timer then launch_timer.fn() end
	fire("window.open_early", raced_browser)
	if #timers ~= timers_before + 1 then
		die("HAL-120: post-launch +under-special window did not schedule special dismissal")
	end

	-- (f) Nil/expired userdata and empty initial class do not crash or dispatch.
	recorded = {}
	fire("window.open", nil)
	fire("window.open", { address = "0x106", class = "ardia", floating = false, workspace = nil })
	fire("window.open", { address = "0x107", class = "", floating = false, workspace = tasks_ws, monitor = mon })
	if #recorded ~= 0 then
		die("HAL-120: nil/empty-class window.open unexpectedly dispatched")
	end

	specials_mod.list.tasks = orig_tasks
	specials_mod.list.activity = orig_activity
	_G.hl.dispatch = orig_dispatch
	_G.hl.timer = orig_timer
	_G.hl.exec_cmd = orig_exec
	_G.hl.get_windows = orig_get_windows
	_G.hl.get_active_workspace = orig_get_active_ws
end

-- Regression test: util.set_bar_position toggles bar_bottom and flips gaps_out edge cleanly;
-- non-floating Bitwarden browser tabs must not warp the cursor.
do
	local util_mod = require("hyprland.util")
	local before = #state.configs
	util_mod.set_bar_position("bottom")
	if not util_mod.bar_bottom() then
		die("util.set_bar_position('bottom') did not set bar_bottom()")
	end
	local last_cfg = state.configs[#state.configs]
	if #state.configs <= before or type(last_cfg) ~= "table" or type(last_cfg.general) ~= "table"
		or last_cfg.general.gaps_out.bottom < last_cfg.general.gaps_out.top then
		die("util.set_bar_position('bottom') did not place bar gap on bottom edge")
	end
	util_mod.set_bar_position("top")
	if util_mod.bar_bottom() then
		die("util.set_bar_position('top') did not clear bar_bottom()")
	end

	local disp_before = #state.dispatches
	for _, fn in ipairs(state.events["window.open"] or {}) do
		fn({ class = "firefox", title = "Bitwarden", floating = false, at = { x = 0, y = 0 }, size = { x = 800, y = 600 } })
	end
	if #state.dispatches ~= disp_before then
		die("non-floating Bitwarden window triggered cursor warp")
	end
end

print(string.format("hyprland.lua ok: %d binds, %d window rules, %d configs", #state.binds, #state.window_rules, #state.configs))
