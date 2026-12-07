-- The workspaces are one row across the monitors: SUPER + 1..9 count along it, H / L
-- go past a workspace's last window (past the row's end, to one new workspace),
-- SHIFT takes the window along. Swipes do the same along each monitor.

local monitors = require("hyprland.monitors")
local util = require("hyprland.util")

local nowhere = { x = math.huge, y = math.huge }
local opposite = { left = "right", right = "left" }
local PARKED_WS = monitors.PARKED_WS

local function row()
	local out = {}
	for _, ws in ipairs(hl.get_workspaces()) do
		-- Not the closed panel's: focus would go where nothing can be seen.
		if not ws.special and (ws.monitor == nil or ws.monitor.name ~= monitors.parked) then
			table.insert(out, ws)
		end
	end
	local panel = monitors.panel_name()
	table.sort(out, function(a, b)
		local ma, mb = a.monitor or nowhere, b.monitor or nowhere
		-- The laptop's own come first, wherever the panel stands.
		if (ma.name == panel) ~= (mb.name == panel) then
			return ma.name == panel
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
	local win = hl.get_active_window()
	local current = win and win.workspace
	if current == nil or current.special then
		current = hl.get_active_workspace()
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
	for _, ws in ipairs(hl.get_workspaces()) do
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
		hl.dispatch(hl.dsp.focus({ monitor = last.monitor.name }))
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
	for _, ws in ipairs(hl.get_workspaces()) do
		if not ws.special and ws.id >= free and ws.id < PARKED_WS then
			table.insert(ids, ws.id)
		end
	end
	table.sort(ids, function(a, b)
		return a > b
	end)
	for _, id in ipairs(ids) do
		hl.dispatch(hl.dsp.workspace.change_id({ workspace = id, id = id + 1 }))
	end
	return free
end

-- A swipe makes a new workspace only past the last; by id (use_r), also before the first: that
-- from a first with windows, as with the keys, a free id before it, none before the next.
local swipes_by_id = false
local syncing = false

local function sync_swipe(depth)
	if syncing then
		return
	end
	depth = type(depth) == "number" and depth or 0
	syncing = true
	local current = hl.get_active_workspace()
	local workspaces, own, taken = row(), {}, taken_ids()
	for _, ws in ipairs(workspaces) do
		if current ~= nil and current.monitor ~= nil and ws.monitor ~= nil and ws.monitor.name == current.monitor.name then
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
			return sync_swipe(depth + 1)
		end
		for id = first.id + 1, (second and second.id or 1) - 1 do
			if not taken[id] then
				hl.dispatch(hl.dsp.workspace.change_id({ workspace = second.id, id = id }))
				break
			end
		end
	end
	if by_id ~= swipes_by_id then
		swipes_by_id = by_id
		hl.config({ gestures = { workspace_swipe_use_r = by_id } })
	end
	syncing = false
end

-- Compacts visible workspaces to start from 1 in row order, keeping one free id before the
-- focused monitor's first workspace when it has windows so left-swipe still creates a new one.
local function compact()
	if syncing then
		return
	end
	local workspaces = row()
	if workspaces[1] == nil then
		return
	end
	syncing = true
	local current = hl.get_active_workspace()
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
			hl.dispatch(hl.dsp.workspace.change_id({ workspace = m.from, id = m.want }))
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
				hl.dispatch(hl.dsp.workspace.change_id({ workspace = m.from, id = tmp }))
				m.from = tmp
			end
		end
		for _, m in ipairs(remaining) do
			if not used[m.want] then
				used[m.from] = nil
				used[m.want] = true
				hl.dispatch(hl.dsp.workspace.change_id({ workspace = m.from, id = m.want }))
			end
		end
	end
	syncing = false
	sync_swipe()
end

for _, event in ipairs({
	"workspace.active",
	"monitor.focused",
	"window.open",
	"window.destroy",
	"window.move_to_workspace",
}) do
	hl.on(event, function()
		sync_swipe()
	end)
end
for _, event in ipairs({
	"workspace.removed",
	"workspace.move_to_monitor",
	"monitor.removed",
}) do
	hl.on(event, function()
		compact()
	end)
end
monitors.on_change = compact
compact()

-- Whether Hyprland's focus and swap find a window on that side: a tiled one past `win`'s
-- edge and level with it. Not from a floating or fullscreen `win`; floating ones never count.
local function anything_beyond(win, dir)
	if win == nil or win.workspace == nil or win.floating or win.fullscreen > 0 then
		return false
	end
	for _, w in ipairs(hl.get_windows({ workspace = win.workspace, mapped = true, floating = false })) do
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
	for _, w in ipairs(hl.get_windows({ workspace = win.workspace, mapped = true })) do
		local x = w.at.x + w.size.x / 2
		local distance = dir == "left" and middle - x or x - middle
		if not w.hidden and distance > 0 and (best == nil or distance < best_distance) then
			best, best_distance = w, distance
		end
	end
	return best
end

-- The tiled window of `ws` nearest its `side`, the top one of a column: the
-- way in from that side.
local function window_at_side(ws, side)
	local best, best_key
	for _, w in ipairs(hl.get_windows({ workspace = ws, mapped = true, floating = false })) do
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

-- Onto another monitor's workspace the window flies; a workspace that slides in
-- brings it along in place.
local function move(win, id)
	local target = hl.get_workspace(id)
	local slides = target == nil or not target.visible
	if slides then
		hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = "1", window = win }))
	end
	hl.dispatch(hl.dsp.window.move({ workspace = id, window = win }))
	if slides then
		hl.timer(function()
			hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = "unset", window = win }))
		end, { timeout = 100, type = "oneshot" })
	end
end

-- Sends `win` to place `n` of the row, or past an end to a new workspace; alone
-- there, it leaves its old one empty, which Hyprland removes: still one new.
local function send(win, workspaces, n)
	local ws = workspaces[n]
	move(win, ws and ws.id or n < 1 and new_first(workspaces) or new_last(workspaces))
end

local M = {}

-- To the window on that side, or on past the edge to the next workspace; past
-- the row's end to a new one, but from an empty one nowhere further.
function M.focus(dir)
	local win = hl.get_active_window()
	if anything_beyond(win, dir) then
		hl.dispatch(hl.dsp.focus({ direction = dir }))
		return
	end
	local beside = win ~= nil and win.floating and win.fullscreen == 0 and nearest_from_floating(win, dir)
	if beside then
		hl.dispatch(hl.dsp.focus({ window = beside }))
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
			hl.dispatch(hl.dsp.focus({ workspace = n < 1 and new_first(workspaces) or new_last(workspaces) }))
		end
		return
	end
	hl.dispatch(hl.dsp.focus({ workspace = ws.id }))
	-- Coming in from the left, the first window in; from the right, the last.
	local entry = window_at_side(ws, opposite[dir])
	if entry ~= nil then
		hl.dispatch(hl.dsp.focus({ window = entry }))
	end
end

-- Swaps the window with the one on that side, or with none there takes it on
-- to the next workspace of the row.
function M.throw(dir)
	local win = hl.get_active_window()
	if anything_beyond(win, dir) then
		hl.dispatch(hl.dsp.window.swap({ direction = dir }))
		return
	end
	local workspaces, i = here()
	if win == nil or i == nil then
		return
	end
	local n = i + (dir == "left" and -1 or 1)
	-- Dwindle splits the window nearest the cursor, on its side: the cursor waits
	-- in the gap the window came in by.
	local edge = workspaces[n] and window_at_side(workspaces[n], opposite[dir])
	local m = edge and workspaces[n].monitor
	if m ~= nil then
		local last = dir == "left"
		local mw = util.logical_size(m)
		hl.dispatch(hl.dsp.cursor.move({
			x = last and m.x + mw - 1 or m.x,
			y = edge.at.y + edge.size.y / 2 + (last and 1 or -1),
		}))
	end
	send(win, workspaces, n)
end

-- One workspace along the row; past its end a new one, but from an empty one nowhere.
function M.step(dir)
	local workspaces, i = here()
	if i == nil then
		return
	end
	local n = i + (dir == "left" and -1 or 1)
	local ws = workspaces[n]
	if ws ~= nil then
		hl.dispatch(hl.dsp.focus({ workspace = ws.id }))
	elseif workspaces[i].windows > 0 then
		hl.dispatch(hl.dsp.focus({ workspace = n < 1 and new_first(workspaces) or new_last(workspaces) }))
	end
end

-- The workspace at place n of the row, or a new one past its end.
function M.focus_nth(n)
	local workspaces = row()
	local ws = workspaces[n]
	hl.dispatch(hl.dsp.focus({ workspace = ws and ws.id or new_last(workspaces) }))
end

function M.send_nth(n)
	local win = hl.get_active_window()
	if win ~= nil then
		send(win, row(), n)
	end
end

-- Keeps a floating window within its monitor's usable window space (screen minus bar,
-- outer gaps, and borders), shrinking and nudging it back in if needed.
local function clamp_floating(w, fallback_monitor)
	if w == nil or not w.floating or w.pinned or (w.fullscreen or 0) > 0 then
		return
	end
	local m = w.monitor or fallback_monitor
	if m == nil or type(w.size) ~= "table" or type(w.at) ~= "table" then
		return
	end
	local mw, mh = util.logical_size(m)
	local r = type(m.reserved) == "table" and m.reserved or {}
	local g = hl.get_config("general.gaps_out")
	local b = tonumber(hl.get_config("general.border_size")) or 0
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
		hl.dispatch(hl.dsp.window.resize({ x = nw, y = nh, relative = false, window = w }))
	end
	local nx = math.max(min_x, math.min(w.at.x, min_x + max_w - nw))
	local ny = math.max(min_y, math.min(w.at.y, min_y + max_h - nh))
	if nx ~= w.at.x or ny ~= w.at.y then
		hl.dispatch(hl.dsp.window.move({ x = nx, y = ny, relative = false, window = w }))
	end
end

-- Floats every window on the active workspace if any is tiled, otherwise tiles them all back.
function M.toggle_floating()
	local ws = hl.get_active_special_workspace() or hl.get_active_workspace()
	if ws == nil then
		return
	end
	local wins, any_tiled = {}, false
	for _, w in ipairs(hl.get_windows({ workspace = ws, mapped = true })) do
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
		hl.dispatch(hl.dsp.window.float({ action = action, window = w }))
	end
	if any_tiled then
		for _, w in ipairs(wins) do
			local live = w.address and hl.get_window("address:" .. w.address) or w
			clamp_floating(live, ws.monitor)
		end
	end
end

hl.on("window.update_state", function(w, changes)
	if w ~= nil and changes ~= nil and changes.float and w.floating then
		clamp_floating(w, w.workspace and w.workspace.monitor)
	end
end)

-- Takes `win` to the workspace beside its own on the same monitor, past the monitor's
-- end to a new one; alone there, a new one would be the same place: it stays.
local function carry(win, dir)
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
		-- Moved onto a hidden workspace, a dragged window stays unseen once it shows.
		hl.dispatch(hl.dsp.focus({ workspace = id }))
		hl.dispatch(hl.dsp.window.move({ workspace = id, window = win, silent = true }))
	end
end

-- While a window is dragged, the pointer resting at a monitor's left or right edge
-- (not one into another monitor) carries it along that monitor's workspaces.
local drag = { on = false, rested = 0, ticks = 0 }

-- hl.get_monitor_at gives the nearest one for a point off every monitor.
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
	-- A release missed (a reload mid-drag) would leave it on, and backwards.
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
		carry(win, dir)
		-- Held on, one more each second.
		drag.rested = -6
	end
end, { timeout = 100, type = "repeat" })
edge_watch:set_enabled(false)

-- The drag bind calls it on press and again on release.
function M.drag_toggled()
	drag.on = not drag.on
	drag.rested, drag.ticks = 0, 0
	edge_watch:set_enabled(drag.on)
end

return M
