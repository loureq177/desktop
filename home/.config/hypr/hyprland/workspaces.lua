-- Unified monitor-topology and workspace-row engine:
-- - Places monitors from local.lua + displays.lua and parks/unparks the laptop panel on lid close/open.
-- - Orders visible workspaces into one row across active monitors (laptop first, then left-to-right),
--   compacting ids, spreading spares onto newly attached screens, and keeping a free id for left-swipe.
-- - Handles directional focus/throw/step, edge-drag carry, and floating window clamping.

local util = require("hyprland.util")

local PARKED = "-20000x-20000"
local PARKED_WS = 999
local GAP = 1500
local nowhere = { x = math.huge, y = math.huge }
local opposite = { left = "right", right = "left" }

-- Resolve the lid ACPI path once; subsequent reads use io.open with zero shell forks.
local lid_checked, lid_path = false, nil
local function acpi_lid_closed()
	if not lid_checked then
		lid_checked = true
		local p = io.popen("ls /proc/acpi/button/lid/*/state 2>/dev/null")
		if p ~= nil then
			lid_path = p:read("*l")
			p:close()
		end
	end
	if lid_path == nil then
		return false
	end
	local f = io.open(lid_path, "r")
	if f == nil then
		return false
	end
	local out = f:read("*a") or ""
	f:close()
	return out:find("closed", 1, true) ~= nil
end

local M = {}

-- Builds an isolated workspace-row + monitor-parking controller against an injected adapter:
--   env = { hl = <compositor>, machine = <machine>, lid_closed = fn, load_displays = fn }
function M.create(env)
	local api = env.hl
	local machine = env.machine or { monitors = {} }
	local laptop = machine.laptop
	local lid_closed = env.lid_closed or function()
		return false
	end
	local load_displays = env.load_displays or function()
		return {}
	end

	local applied = nil
	local parked = nil
	local swipes_by_id = false
	local syncing = false

	local S = { PARKED_WS = PARKED_WS }

	function S.is_parked()
		return parked
	end

	local function rule(m, position, saved)
		local chosen = (saved or load_displays())[m.output] or {}
		api.monitor({
			output = m.output,
			mode = chosen.mode or m.mode or "preferred",
			-- Parked stays parked: the arrangement is for a panel in use.
			position = position ~= PARKED and chosen.position or position,
			scale = chosen.scale or m.scale or 1,
			transform = chosen.transform or m.transform,
			vrr = chosen.vrr or m.vrr,
		})
	end

	function S.init_rules()
		local saved_at_start = load_displays()
		local listed = {}
		if laptop then
			listed[laptop.output] = true
		end
		for _, m in ipairs(machine.monitors or {}) do
			listed[m.output] = true
			rule(m, m.position or "auto", saved_at_start)
		end
		for output in pairs(saved_at_start) do
			if not listed[output] then
				rule({ output = output }, "auto", saved_at_start)
			end
		end
		api.monitor({ output = "", mode = "preferred", position = "auto", scale = 1 })
	end

	local function panel()
		return laptop and api.get_monitor(laptop.output) or nil
	end

	local function panel_name()
		local p = panel()
		return p and p.name or nil
	end

	-- FALLBACK is Hyprland's stand-in while no real output is left.
	local function externals()
		local p, out = panel(), {}
		for _, m in ipairs(api.get_monitors()) do
			if m.name ~= "FALLBACK" and (p == nil or m.name ~= p.name) then
				table.insert(out, m)
			end
		end
		return out
	end

	local function panel_position()
		for _, m in ipairs(machine.monitors or {}) do
			if m.laptop and api.get_monitor(m.output) ~= nil then
				return m.laptop
			end
		end
		return "auto"
	end

	local function dpms(action, name)
		api.dispatch(api.dsp.dpms({ action = action, monitor = name }))
	end

	local function row()
		local out = {}
		for _, ws in ipairs(api.get_workspaces()) do
			-- Not the closed panel's: focus would go where nothing can be seen.
			if not ws.special and (ws.monitor == nil or ws.monitor.name ~= parked) then
				table.insert(out, ws)
			end
		end
		local pname = panel_name()
		table.sort(out, function(a, b)
			local ma, mb = a.monitor or nowhere, b.monitor or nowhere
			-- The laptop's own come first, wherever the panel stands.
			if (ma.name == pname) ~= (mb.name == pname) then
				return ma.name == pname
			end
			if ma.x ~= mb.x then
				return ma.x < mb.x
			end
			if ma.y ~= mb.y then
				return ma.y < mb.y
			end
			return a.id < b.id
		end)
		return out
	end

	-- The row, and the place in it of the focused workspace; on a special workspace,
	-- of the one under it: leaving it goes on from there, as SUPER + 1..9 do.
	local function here()
		local win = api.get_active_window()
		local current = win and win.workspace
		if current == nil or current.special then
			current = api.get_active_workspace()
		end
		local workspaces = row()
		for i, ws in ipairs(workspaces) do
			if current ~= nil and ws.id == current.id then
				return workspaces, i
			end
		end
		return workspaces, nil
	end

	local function taken_ids()
		local used = {}
		for _, ws in ipairs(api.get_workspaces()) do
			if not ws.special then
				used[ws.id] = true
			end
		end
		return used
	end

	local function max_id(workspaces)
		local top = 0
		for _, ws in ipairs(workspaces) do
			if ws.id < PARKED_WS then
				top = math.max(top, ws.id)
			end
		end
		return top
	end

	-- The id of a new workspace past the end of the row. Hyprland makes it on the focused
	-- monitor: the row's last one, or it would land in the middle of the row.
	local function new_last(workspaces)
		local last = workspaces[#workspaces]
		if last ~= nil and last.monitor ~= nil then
			api.dispatch(api.dsp.focus({ monitor = last.monitor.name }))
		end
		local used = taken_ids()
		local id = max_id(workspaces) + 1
		while used[id] do
			id = id + 1
		end
		return id
	end

	-- A new id before the row's start, or before id `from`: the workspaces from there
	-- move one id up, highest first, as an id in use cannot be taken.
	local function new_first(workspaces, from)
		local free = from or (workspaces[1] and workspaces[1].id)
		if free == nil then
			return 1
		end
		local ids = {}
		for _, ws in ipairs(api.get_workspaces()) do
			if not ws.special and ws.id >= free and ws.id < PARKED_WS then
				table.insert(ids, ws.id)
			end
		end
		table.sort(ids, function(a, b)
			return a > b
		end)
		for _, id in ipairs(ids) do
			api.dispatch(api.dsp.workspace.change_id({ workspace = id, id = id + 1 }))
		end
		return free
	end

	-- A swipe makes a new workspace only past the last; by id (use_r), also before the first: that
	-- from a first with windows, as with the keys, a free id before it, none before the next.
	function S.sync_swipe(depth)
		if syncing then
			return
		end
		depth = type(depth) == "number" and depth or 0
		syncing = true
		local current = api.get_active_workspace()
		local workspaces, own, taken = row(), {}, taken_ids()
		for _, ws in ipairs(workspaces) do
			if
				current ~= nil
				and current.monitor ~= nil
				and ws.monitor ~= nil
				and ws.monitor.name == current.monitor.name
			then
				table.insert(own, ws)
			end
		end
		local first, second = own[1], own[2]
		local by_id = current ~= nil and first ~= nil and first.id == current.id and first.windows > 0
		if by_id then
			local room = false
			for id = 1, first.id - 1 do
				room = room or not taken[id]
			end
			if not room and depth < 4 then
				new_first(workspaces, first.id)
				syncing = false
				return S.sync_swipe(depth + 1)
			end
			for id = first.id + 1, (second and second.id or 1) - 1 do
				if not taken[id] then
					api.dispatch(api.dsp.workspace.change_id({ workspace = second.id, id = id }))
					break
				end
			end
		end
		if by_id ~= swipes_by_id then
			swipes_by_id = by_id
			api.config({ gestures = { workspace_swipe_use_r = by_id } })
		end
		syncing = false
	end

	-- Compacts visible workspaces to start from 1 in row order, keeping one free id before the
	-- focused monitor's first workspace when it has windows so left-swipe still creates a new one.
	function S.compact()
		if syncing then
			return
		end
		local workspaces = row()
		if workspaces[1] == nil then
			return
		end
		syncing = true
		local current = api.get_active_workspace()
		local own_first = nil
		if current ~= nil and current.monitor ~= nil then
			for _, ws in ipairs(workspaces) do
				if ws.monitor ~= nil and ws.monitor.name == current.monitor.name then
					own_first = ws
					break
				end
			end
		end
		local reserve_before = current ~= nil
			and own_first ~= nil
			and own_first.id == current.id
			and own_first.windows > 0
			and own_first
			or nil
		local next_id, moves, used = 1, {}, taken_ids()
		for _, ws in ipairs(workspaces) do
			if ws == reserve_before then
				next_id = next_id + 1
			end
			if ws.id ~= next_id then
				table.insert(moves, { from = ws.id, want = next_id })
			end
			next_id = next_id + 1
		end
		-- Direct moves first when the target is free (no temp ids in normal downward compaction).
		local remaining = {}
		for _, m in ipairs(moves) do
			if not used[m.want] then
				used[m.from] = nil
				used[m.want] = true
				api.dispatch(api.dsp.workspace.change_id({ workspace = m.from, id = m.want }))
			else
				table.insert(remaining, m)
			end
		end
		if remaining[1] ~= nil then
			local needed = {}
			for _, m in ipairs(remaining) do
				needed[m.want] = true
			end
			local tmp = 500
			for _, m in ipairs(remaining) do
				if needed[m.from] then
					while used[tmp] do
						tmp = tmp + 1
					end
					used[m.from] = nil
					used[tmp] = true
					api.dispatch(api.dsp.workspace.change_id({ workspace = m.from, id = tmp }))
					m.from = tmp
				end
			end
			for _, m in ipairs(remaining) do
				if not used[m.want] then
					used[m.from] = nil
					used[m.want] = true
					api.dispatch(api.dsp.workspace.change_id({ workspace = m.from, id = m.want }))
				end
			end
		end
		syncing = false
		S.sync_swipe()
	end

	-- Applied again only when it changes: a rule for the panel is itself a monitor change.
	function S.place(closed_override)
		if laptop == nil then
			return
		end
		local p, others = panel(), externals()
		local closed = type(closed_override) == "boolean" and closed_override or lid_closed()
		local is_parked = closed and others[1] ~= nil
		local position = is_parked and PARKED or panel_position()
		if position ~= applied then
			applied = position
			rule(laptop, position)
		end
		local was_parked = parked
		parked = is_parked and p and p.name or nil
		if p == nil then
			return
		end
		local moved = false
		if is_parked then
			local target = others[1]
			local target_ws = target.active_workspace
			local prev_ws = not p.focused and api.get_active_workspace() or nil
			local prev_win = not p.focused and api.get_active_window() or nil
			for _, ws in ipairs(api.get_workspaces()) do
				if not ws.special and ws.windows > 0 and ws.monitor ~= nil and ws.monitor.name == p.name then
					api.dispatch(api.dsp.workspace.move({ workspace = ws.id, monitor = target.name }))
					moved = true
				end
			end
			-- Park the closed panel's leftover empty workspace out of the 1..N range.
			for _, ws in ipairs(api.get_workspaces()) do
				if
					not ws.special
					and ws.windows == 0
					and ws.monitor ~= nil
					and ws.monitor.name == p.name
					and ws.id ~= PARKED_WS
					and api.get_workspace(PARKED_WS) == nil
				then
					api.dispatch(api.dsp.workspace.change_id({ workspace = ws.id, id = PARKED_WS }))
					break
				end
			end
			-- Moving workspaces onto target activates them there; restore what the user was viewing.
			if moved and target_ws ~= nil and not target_ws.special and (target_ws.windows or 0) > 0 then
				api.dispatch(api.dsp.focus({ workspace = target_ws.id }))
			end
			if prev_win ~= nil then
				api.dispatch(api.dsp.focus({ window = prev_win }))
			elseif prev_ws ~= nil and not prev_ws.special then
				api.dispatch(api.dsp.focus({ workspace = prev_ws.id }))
			elseif p.focused then
				api.dispatch(api.dsp.focus({ monitor = target.name }))
			end
		end
		dpms(closed and "off" or "on", p.name)
		if parked ~= was_parked or moved then
			S.compact()
		end
	end

	-- A dock's outputs share one link: turned on together, the second one keeps no picture while
	-- the driver says it is on. One at a time they all get one.
	local function one_by_one(names, step_fn)
		for i, name in ipairs(names) do
			api.timer(function()
				step_fn(name)
			end, { timeout = 1 + (i - 1) * GAP, type = "oneshot" })
		end
	end

	local function external_names()
		local names = {}
		for _, m in ipairs(externals()) do
			table.insert(names, m.name)
		end
		return names
	end

	-- Brings screens back (hypridle.conf), all but a panel under a closed lid.
	function S.wake(cycle, closed_override)
		S.place(closed_override)
		if cycle then
			one_by_one(external_names(), function(name)
				dpms("off", name)
				api.timer(function()
					dpms("on", name)
				end, { timeout = 800, type = "oneshot" })
			end)
		else
			one_by_one(external_names(), function(name)
				dpms("on", name)
			end)
		end
	end

	-- Taken out of displays.lua: a reload leaves a screen under the catch-all rule as it was.
	function S.forget(output)
		if laptop and output == laptop.output then
			return rule(laptop, applied or "auto")
		end
		for _, m in ipairs(machine.monitors or {}) do
			if m.output == output then
				return rule(m, m.position or "auto")
			end
		end
		rule({ output = output }, "auto")
	end

	-- Screens with nothing on them take workspaces from those holding several, left to right
	-- and in order, the last one all that is left; each screen keeps its first.
	function S.spread()
		local screens, held = {}, {}
		for _, m in ipairs(api.get_monitors()) do
			if m.name ~= "FALLBACK" and m.name ~= parked then
				table.insert(screens, m)
				held[m.name] = {}
			end
		end
		table.sort(screens, function(a, b)
			if a.x ~= b.x then
				return a.x < b.x
			end
			return a.y < b.y
		end)
		local seen = {}
		for _, w in ipairs(api.get_windows({ mapped = true })) do
			local ws = w.workspace
			if
				ws ~= nil
				and not ws.special
				and not seen[ws.id]
				and ws.monitor ~= nil
				and held[ws.monitor.name] ~= nil
			then
				seen[ws.id] = true
				table.insert(held[ws.monitor.name], { id = ws.id, window = w })
			end
		end
		local empty, spare = {}, {}
		for _, m in ipairs(screens) do
			local items = held[m.name]
			table.sort(items, function(a, b)
				return a.id < b.id
			end)
			if items[1] == nil then
				table.insert(empty, m.name)
			end
			for i = 2, #items do
				table.insert(spare, items[i].window)
			end
		end
		if empty[1] == nil or spare[1] == nil then
			return
		end
		local active = api.get_active_window()
		for i, name in ipairs(empty) do
			local shown
			while spare[1] ~= nil and (shown == nil or i == #empty) do
				local w = table.remove(spare, 1)
				shown = shown or w
				api.dispatch(api.dsp.workspace.move({ workspace = w.workspace.id, monitor = name }))
			end
			if shown ~= nil then
				api.dispatch(api.dsp.focus({ workspace = shown.workspace.id }))
			end
		end
		if active ~= nil then
			api.dispatch(api.dsp.focus({ window = active }))
		end
		S.compact()
	end

	-- Whether Hyprland's focus and swap find a window on that side: a tiled one past `win`'s
	-- edge and level with it. Not from a floating or fullscreen `win`; floating ones never count.
	local function anything_beyond(win, dir)
		if win == nil or win.workspace == nil or win.floating or (win.fullscreen or 0) > 0 then
			return false
		end
		for _, w in ipairs(api.get_windows({ workspace = win.workspace, mapped = true, floating = false })) do
			local past = dir == "left" and w.at.x + w.size.x <= win.at.x
				or dir == "right" and w.at.x >= win.at.x + win.size.x
			local level = math.min(w.at.y + w.size.y, win.at.y + win.size.y) - math.max(w.at.y, win.at.y)
			if not w.hidden and past and level > 1 then
				return true
			end
		end
		return false
	end

	-- From a floating window Hyprland only looks among the floating ones: the nearest
	-- of any kind on that side, by its middle.
	local function nearest_from_floating(win, dir)
		local middle = win.at.x + win.size.x / 2
		local best, best_distance
		for _, w in ipairs(api.get_windows({ workspace = win.workspace, mapped = true })) do
			local x = w.at.x + w.size.x / 2
			local distance = dir == "left" and middle - x or x - middle
			if not w.hidden and distance > 0 and (best == nil or distance < best_distance) then
				best, best_distance = w, distance
			end
		end
		return best
	end

	-- The tiled window of `ws` nearest its `side`, the top one of a column: the way in from that side.
	local function window_at_side(ws, side)
		local best, best_key
		for _, w in ipairs(api.get_windows({ workspace = ws, mapped = true, floating = false })) do
			local key = side == "left" and w.at.x or -(w.at.x + w.size.x)
			if
				not w.hidden
				and (best == nil or key < best_key or key == best_key and w.at.y < best.at.y)
			then
				best, best_key = w, key
			end
		end
		return best
	end

	local function move(win, id)
		local target = api.get_workspace(id)
		local slides = target == nil or not target.visible
		if slides then
			api.dispatch(api.dsp.window.set_prop({ prop = "no_anim", value = "1", window = win }))
		end
		api.dispatch(api.dsp.window.move({ workspace = id, window = win }))
		if slides then
			api.timer(function()
				api.dispatch(api.dsp.window.set_prop({ prop = "no_anim", value = "unset", window = win }))
			end, { timeout = 100, type = "oneshot" })
		end
	end

	local function send(win, workspaces, n)
		local ws = workspaces[n]
		move(win, ws and ws.id or n < 1 and new_first(workspaces) or new_last(workspaces))
	end

	function S.focus(dir)
		local win = api.get_active_window()
		if anything_beyond(win, dir) then
			api.dispatch(api.dsp.focus({ direction = dir }))
			return
		end
		local beside = win ~= nil and win.floating and (win.fullscreen or 0) == 0 and nearest_from_floating(win, dir)
		if beside then
			api.dispatch(api.dsp.focus({ window = beside }))
			return
		end
		local workspaces, i = here()
		if i == nil then
			return
		end
		local n = i + (dir == "left" and -1 or 1)
		local ws = workspaces[n]
		if ws == nil then
			if workspaces[i].windows > 0 then
				api.dispatch(api.dsp.focus({ workspace = n < 1 and new_first(workspaces) or new_last(workspaces) }))
			end
			return
		end
		api.dispatch(api.dsp.focus({ workspace = ws.id }))
		local entry = window_at_side(ws, opposite[dir])
		if entry ~= nil then
			api.dispatch(api.dsp.focus({ window = entry }))
		end
	end

	function S.throw(dir)
		local win = api.get_active_window()
		if anything_beyond(win, dir) then
			api.dispatch(api.dsp.window.swap({ direction = dir }))
			return
		end
		local workspaces, i = here()
		if win == nil or i == nil then
			return
		end
		local n = i + (dir == "left" and -1 or 1)
		local edge = workspaces[n] and window_at_side(workspaces[n], opposite[dir])
		local m = edge and workspaces[n].monitor
		if m ~= nil then
			local last = dir == "left"
			local mw = util.logical_size(m)
			api.dispatch(api.dsp.cursor.move({
				x = last and m.x + mw - 1 or m.x,
				y = edge.at.y + edge.size.y / 2 + (last and 1 or -1),
			}))
		end
		send(win, workspaces, n)
	end

	function S.step(dir)
		local workspaces, i = here()
		if i == nil then
			return
		end
		local n = i + (dir == "left" and -1 or 1)
		local ws = workspaces[n]
		if ws ~= nil then
			api.dispatch(api.dsp.focus({ workspace = ws.id }))
		elseif workspaces[i].windows > 0 then
			api.dispatch(api.dsp.focus({ workspace = n < 1 and new_first(workspaces) or new_last(workspaces) }))
		end
	end

	function S.focus_nth(n)
		local workspaces = row()
		local ws = workspaces[n]
		api.dispatch(api.dsp.focus({ workspace = ws and ws.id or new_last(workspaces) }))
	end

	function S.send_nth(n)
		local win = api.get_active_window()
		if win ~= nil then
			send(win, row(), n)
		end
	end

	-- Keeps a floating window within its monitor's usable window space (screen minus bar,
	-- outer gaps, and borders), shrinking and nudging it back in if needed.
	function S.clamp_floating(w, fallback_monitor)
		if w == nil or not w.floating or w.pinned or (w.fullscreen or 0) > 0 then
			return
		end
		local m = w.monitor or fallback_monitor
		if m == nil or type(w.size) ~= "table" or type(w.at) ~= "table" then
			return
		end
		local mw, mh = util.logical_size(m)
		local r = type(m.reserved) == "table" and m.reserved or {}
		local g = api.get_config("general.gaps_out")
		local b = tonumber(api.get_config("general.border_size")) or 0
		local gt = type(g) == "table" and (g.top or 0) or (tonumber(g) or 0)
		local gr = type(g) == "table" and (g.right or 0) or (tonumber(g) or 0)
		local gb = type(g) == "table" and (g.bottom or 0) or (tonumber(g) or 0)
		local gl = type(g) == "table" and (g.left or 0) or (tonumber(g) or 0)
		local min_x = math.floor(m.x + (r.left or 0) + gl + b)
		local min_y = math.floor(m.y + (r.top or 0) + gt + b)
		local max_w = math.max(100, math.floor(mw - (r.left or 0) - (r.right or 0) - gl - gr - 2 * b))
		local max_h = math.max(100, math.floor(mh - (r.top or 0) - (r.bottom or 0) - gt - gb - 2 * b))
		local nw = math.min(w.size.x, max_w)
		local nh = math.min(w.size.y, max_h)
		if nw < w.size.x or nh < w.size.y then
			api.dispatch(api.dsp.window.resize({ x = nw, y = nh, relative = false, window = w }))
		end
		local nx = math.max(min_x, math.min(w.at.x, min_x + max_w - nw))
		local ny = math.max(min_y, math.min(w.at.y, min_y + max_h - nh))
		if nx ~= w.at.x or ny ~= w.at.y then
			api.dispatch(api.dsp.window.move({ x = nx, y = ny, relative = false, window = w }))
		end
	end

	-- Floats every window on the active workspace if any is tiled, otherwise tiles them all back.
	function S.toggle_floating()
		local ws = api.get_active_special_workspace() or api.get_active_workspace()
		if ws == nil then
			return
		end
		local wins, any_tiled = {}, false
		for _, w in ipairs(api.get_windows({ workspace = ws, mapped = true })) do
			if not w.hidden and not w.pinned then
				table.insert(wins, w)
				if not w.floating then
					any_tiled = true
				end
			end
		end
		if wins[1] == nil then
			return
		end
		local action = any_tiled and "set" or "unset"
		for _, w in ipairs(wins) do
			api.dispatch(api.dsp.window.float({ action = action, window = w }))
		end
		if any_tiled then
			for _, w in ipairs(wins) do
				local live_win = w.address and api.get_window("address:" .. w.address) or w
				S.clamp_floating(live_win, ws.monitor)
			end
		end
	end

	-- Takes `win` to the workspace beside its own on the same monitor, past the monitor's
	-- end to a new one; alone there, a new one would be the same place: it stays.
	function S.carry(win, dir)
		local current = win.workspace
		if current == nil or current.special or current.monitor == nil then
			return
		end
		local workspaces, own, i = row(), {}, nil
		for _, ws in ipairs(workspaces) do
			if ws.monitor ~= nil and ws.monitor.name == current.monitor.name then
				table.insert(own, ws)
				if ws.id == current.id then
					i = #own
				end
			end
		end
		if i == nil then
			return
		end
		local beside = own[i + (dir == "left" and -1 or 1)]
		local id = beside and beside.id
		if id == nil and current.windows > 1 then
			if dir == "left" then
				id = new_first(workspaces, own[1].id)
			else
				local used = taken_ids()
				id = max_id(workspaces) + 1
				while used[id] do
					id = id + 1
				end
			end
		end
		if id ~= nil then
			api.dispatch(api.dsp.focus({ workspace = id }))
			api.dispatch(api.dsp.window.move({ workspace = id, window = win, silent = true }))
		end
	end

	return S
end

-- --- Live Hyprland wiring ----------------------------------------------------

local live = M.create({
	hl = hl,
	machine = util.machine,
	lid_closed = acpi_lid_closed,
	load_displays = function()
		return util.load_table("hypr/displays.lua")
	end,
})

live.init_rules()

local settling = 0
hl.on("monitor.added", function()
	live.place()
	settling = settling + 1
	local mine = settling
	hl.timer(function()
		if mine == settling then
			live.spread()
		end
	end, { timeout = 1000, type = "oneshot" })
end)

hl.on("monitor.removed", function()
	hl.timer(function()
		live.place()
	end, { timeout = 100, type = "oneshot" })
	live.compact()
end)

hl.on("hyprland.start", function()
	hl.timer(function()
		live.place()
	end, { timeout = 1500, type = "oneshot" })
end)

hl.bind("switch:on:Lid Switch", function()
	live.place(true)
end, { locked = true })

hl.bind("switch:off:Lid Switch", function()
	live.wake(false, false)
end, { locked = true })

for _, event in ipairs({
	"workspace.active",
	"monitor.focused",
	"window.open",
	"window.destroy",
	"window.move_to_workspace",
}) do
	hl.on(event, function()
		live.sync_swipe()
	end)
end

for _, event in ipairs({
	"workspace.removed",
	"workspace.move_to_monitor",
}) do
	hl.on(event, function()
		live.compact()
	end)
end

hl.on("window.update_state", function(w, changes)
	if w ~= nil and changes ~= nil and changes.float and w.floating then
		live.clamp_floating(w, w.workspace and w.workspace.monitor)
	end
end)

-- While a window is dragged, the pointer resting at a monitor's left or right edge
-- (not one into another monitor) carries it along that monitor's workspaces.
local drag = { on = false, rested = 0, ticks = 0 }

local function monitor_at(x, y)
	for _, m in ipairs(hl.get_monitors()) do
		local mw, mh = util.logical_size(m)
		if x >= m.x and x < m.x + mw and y >= m.y and y < m.y + mh then
			return m
		end
	end
end

local edge_watch
edge_watch = hl.timer(function()
	drag.ticks = drag.ticks + 1
	if drag.ticks > 600 then
		drag.on = false
		edge_watch:set_enabled(false)
		return
	end
	local c, m, win = hl.get_cursor_pos(), hl.get_monitor_at_cursor(), hl.get_active_window()
	local dir
	if c and m and win then
		local mw = util.logical_size(m)
		local right = m.x + mw
		if c.x < m.x + 2 and monitor_at(m.x - 2, c.y) == nil then
			dir = "left"
		elseif c.x > right - 3 and monitor_at(right + 1, c.y) == nil then
			dir = "right"
		end
	end
	drag.rested = dir and drag.rested + 1 or 0
	if drag.rested == 4 then
		live.carry(win, dir)
		drag.rested = -6
	end
end, { timeout = 100, type = "repeat" })
edge_watch:set_enabled(false)

function M.drag_toggled()
	drag.on = not drag.on
	drag.rested, drag.ticks = 0, 0
	edge_watch:set_enabled(drag.on)
end

live.place()
live.compact()

M.focus = live.focus
M.throw = live.throw
M.step = live.step
M.focus_nth = live.focus_nth
M.send_nth = live.send_nth
M.toggle_floating = live.toggle_floating
M.wake = live.wake
M.forget = live.forget

return M
