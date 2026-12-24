-- Stateful fake Hyprland compositor adapter for tests/tools/hypr_check.lua.

local M = {}

function M.make_dsp_proxy(prefix)
	return setmetatable({}, {
		__index = function(_, key)
			local name = prefix and (prefix .. "." .. key) or key
			return setmetatable({ _name = name }, {
				__call = function(_, ...)
					return { kind = name, args = { ... } }
				end,
				__index = function(_, sub)
					return M.make_dsp_proxy(name)[sub]
				end,
			})
		end,
	})
end

-- Reusable stateful fake compositor adapter for testing workspaces.create(env).
function M.make_fake_hl(init)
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
		focus_calls = {},
		floated = {},
		resized = {},
		moved_win = {},
		dispatches = {},
		on_ws_move = init.on_ws_move,
	}
	f.hl = {
		dsp = M.make_dsp_proxy(nil),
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

return M
