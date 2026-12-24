-- Pure monitor-layout geometry and saved-position helpers for workspaces.lua.

local util = require("hyprland.util")

local M = {}

function M.monitor_output(m)
	if m.description ~= nil and m.description ~= "" then
		return "desc:" .. m.description
	end
	return m.name
end

function M.layout_key(outputs)
	local copy = {}
	for i, o in ipairs(outputs) do
		copy[i] = o
	end
	table.sort(copy)
	return "layout:" .. table.concat(copy, "|")
end

function M.parse_pos(pos)
	if type(pos) ~= "string" then
		return nil, nil
	end
	local x, y = pos:match("^%s*(-?%d+)x(-?%d+)%s*$")
	if x == nil then
		return nil, nil
	end
	return tonumber(x), tonumber(y)
end

function M.rects_overlap(ax, ay, aw, ah, bx, by, bw, bh)
	return ax < bx + bw and bx < ax + aw and ay < by + bh and by < ay + ah
end

function M.rects_touch(ax, ay, aw, ah, bx, by, bw, bh)
	local side = (ax + aw == bx or bx + bw == ax) and ay < by + bh and by < ay + ah
	local stacked = (ay + ah == by or by + bh == ay) and ax < bx + bw and bx < ax + aw
	return side or stacked
end

-- A layout is valid iff no two monitors overlap and every monitor is reachable from every
-- other via positive-length shared edges (zero gaps, zero disconnected islands).
function M.rects_valid(rects)
	local n = #rects
	if n < 2 then
		return true
	end
	for i = 1, n - 1 do
		local a = rects[i]
		for j = i + 1, n do
			local b = rects[j]
			if M.rects_overlap(a.x, a.y, a.w, a.h, b.x, b.y, b.w, b.h) then
				return false
			end
		end
	end
	local seen, queue, count = { [1] = true }, { 1 }, 1
	local head = 1
	while head <= #queue do
		local cur = rects[queue[head]]
		head = head + 1
		for j = 1, n do
			if not seen[j] then
				local b = rects[j]
				if M.rects_touch(cur.x, cur.y, cur.w, cur.h, b.x, b.y, b.w, b.h) then
					seen[j] = true
					count = count + 1
					table.insert(queue, j)
				end
			end
		end
	end
	return count == n
end

-- Returns saved positions for the exact set of active outputs (`layout:<sorted>`),
-- falling back to legacy flat `position` entries only when EVERY active output has one.
function M.saved_positions_for(saved, active_outputs)
	if #active_outputs < 2 then
		return {}
	end
	local keyed = saved[M.layout_key(active_outputs)]
	if type(keyed) == "table" then
		return keyed
	end
	local legacy = {}
	for _, o in ipairs(active_outputs) do
		local entry = saved[o]
		if type(entry) ~= "table" or type(entry.position) ~= "string" then
			return {}
		end
		legacy[o] = entry.position
	end
	return legacy
end

-- Checks whether placing `target_mon` at `pos` alongside `peers` (using each peer's planned
-- `planned[output]` position when moving together, else live x/y) has zero overlaps and zero gaps.
function M.layout_valid(target_mon, pos, peers, planned)
	if target_mon == nil then
		return true
	end
	local tx, ty = M.parse_pos(pos)
	if tx == nil then
		return true
	end
	local tw, th = util.logical_size(target_mon)
	local rects = { { x = tx, y = ty, w = tw, h = th } }
	for _, m in ipairs(peers) do
		if m.name ~= target_mon.name and m.name ~= "FALLBACK" and m.enabled ~= false then
			local out = M.monitor_output(m)
			local px, py = M.parse_pos(planned and planned[out])
			local mx = px ~= nil and px or m.x
			local my = py ~= nil and py or m.y
			if mx ~= nil and my ~= nil and mx > -10000 then
				local mw, mh = util.logical_size(m)
				table.insert(rects, { x = mx, y = my, w = mw, h = mh })
			end
		end
	end
	return M.rects_valid(rects)
end

return M
