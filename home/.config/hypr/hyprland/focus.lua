-- Window focus, app matching, and browser tab-cycling orchestration for Hyprland.

local M = {}

local function class_matches(wcls, classes, order)
	if wcls == "" then return false end
	if classes[wcls] then return true end
	for _, token in ipairs(order) do
		if #token >= 4 and wcls:sub(1, #token + 1) == token .. "-" then return true end
	end
	return false
end

local function split_list(text, sep)
	local out = {}
	for item in tostring(text or ""):gmatch("[^" .. sep .. "]+") do
		local trimmed = item:gsub("^%s+", ""):gsub("%s+$", "")
		if trimmed ~= "" then table.insert(out, trimmed) end
	end
	return out
end

local function workspace_is_special(ws, name)
	if ws == nil or not ws.special then return false end
	local wsname = type(ws.name) == "string" and ws.name or ""
	return wsname == name or wsname == "special:" .. name
end

local function window_by_address(address)
	for _, w in ipairs(hl.get_windows({ mapped = true }) or {}) do
		if w.address == address then return w end
	end
	return nil
end

local function title_has_hint(w, hints)
	local title = type(w.title) == "string" and w.title:lower() or ""
	for _, hint in ipairs(hints) do
		if #hint >= 2 and title:find(hint, 1, true) ~= nil then return true end
	end
	return false
end

local function score_window(w, classes, class_order, hints, pids, target_special)
	local wcls = type(w.class) == "string" and w.class:lower() or ""
	local initial = type(w.initial_class) == "string" and w.initial_class:lower() or ""
	local class_hit = class_matches(wcls, classes, class_order) or class_matches(initial, classes, class_order)
	local pid_hit = pids[tostring(w.pid or "")] == true
	local title = type(w.title) == "string" and w.title:lower() or ""
	local title_hits = 0
	for _, hint in ipairs(hints) do
		if #hint >= 2 and title:find(hint, 1, true) ~= nil then
			title_hits = title_hits + 1
		end
	end
	if not (class_hit or pid_hit or title_hits > 0) then
		return nil
	end
	local score = (class_hit and 100 or 0) + (pid_hit and 80 or 0) + (title_hits > 0 and (60 + (title_hits - 1) * 10) or 0)
	if target_special ~= nil then
		if workspace_is_special(w.workspace, target_special) then
			score = score + 300
		end
	elseif not (w.workspace ~= nil and w.workspace.special) then
		score = score + 10
	end
	return score
end

function M.has_exclusive_layer()
	for _, l in ipairs(hl.get_layers() or {}) do
		if l.keyboard_interactivity == 1 then return true end
	end
	return false
end

-- Runs `fn` once no exclusive layer holds the keyboard (retrying at 10ms intervals).
function M.when_layers_free(fn, tries)
	tries = tries or 30
	if M.has_exclusive_layer() then
		if tries > 0 then
			hl.timer(function()
				M.when_layers_free(fn, tries - 1)
			end, { timeout = 10, type = "oneshot" })
		end
		return
	end
	fn()
end

-- Focuses window `address` once no exclusive layer holds the keyboard.
function M.focus_when_free(address, tries, on_done)
	M.when_layers_free(function()
		hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
		if on_done ~= nil then
			-- Let the compositor hand the keyboard over before keys are sent to the window.
			hl.timer(on_done, { timeout = 150, type = "oneshot" })
		end
	end, tries)
end

-- Focuses a mapped window matching `app_class`, preferring title hits and non-special workspaces.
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

-- Cycles browser tabs with Ctrl+Tab until the window title carries one of `hints`,
-- stopping on a match, after a full lap, when focus moves elsewhere, or after `max_steps`.
function M.select_tab(address, hints, step, first_title, max_steps)
	step = step or 0
	max_steps = max_steps or 60
	local w = window_by_address(address)
	if w == nil or title_has_hint(w, hints) then
		return
	end
	local active = hl.get_active_window()
	if active == nil or active.address ~= address then
		return
	end
	if step >= max_steps or (step >= 2 and w.title == first_title) then
		return
	end
	local origin = first_title or w.title
	hl.dispatch(hl.dsp.send_shortcut({ mods = "CTRL", key = "Tab" }))
	hl.timer(function()
		M.select_tab(address, hints, step + 1, origin, max_steps)
	end, { timeout = 150, type = "oneshot" })
end

-- Focuses the best window for a media/app source by classes, title hints, PIDs, and special name.
function M.focus_source(class_list, title_list, pid_list, special, tabs)
	local classes, class_order = {}, {}
	for _, token in ipairs(split_list(class_list, "\n")) do
		token = token:lower()
		if not classes[token] then
			classes[token] = true
			table.insert(class_order, token)
		end
	end
	local hints = {}
	for _, hint in ipairs(split_list(title_list, "\n")) do
		table.insert(hints, hint:lower())
	end
	local pids = {}
	for _, pid in ipairs(split_list(pid_list, ",")) do
		pids[pid:match("^%d+") or pid] = true
	end
	local target_special = type(special) == "string" and special ~= "" and special or nil

	local best, best_score, best_age = nil, -1, math.huge
	for _, w in ipairs(hl.get_windows({ mapped = true }) or {}) do
		local score = score_window(w, classes, class_order, hints, pids, target_special)
		if score ~= nil then
			local age = type(w.focus_history_id) == "number" and w.focus_history_id or math.huge
			if score > best_score or (score == best_score and age < best_age) then
				best, best_score, best_age = w, score, age
			end
		end
	end
	if best ~= nil and type(best.address) == "string" and best.address ~= "" then
		local on_done = nil
		if tabs ~= nil and tabs ~= "" and #hints > 0 and not title_has_hint(best, hints) then
			local address = best.address
			on_done = function()
				M.select_tab(address, hints)
			end
		end
		M.focus_when_free(best.address, nil, on_done)
		return true
	end
	return false
end

return M
