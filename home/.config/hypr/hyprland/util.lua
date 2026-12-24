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

-- Logical size of monitor `m`, accounting for 90°/270° rotation.
function M.logical_size(m)
	local w, h = m.width / m.scale, m.height / m.scale
	if (m.transform or 0) % 2 == 1 then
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
function M.focus_when_free(address, tries, on_done)
	tries = tries or 30
	for _, l in ipairs(hl.get_layers() or {}) do
		if l.keyboard_interactivity == 1 then
			if tries > 0 then
				hl.timer(function()
					M.focus_when_free(address, tries - 1, on_done)
				end, { timeout = 10, type = "oneshot" })
			end
			return
		end
	end
	hl.dispatch(hl.dsp.focus({ window = "address:" .. address }))
	if on_done ~= nil then
		-- Let the compositor hand the keyboard over before keys are sent to the window.
		hl.timer(on_done, { timeout = 150, type = "oneshot" })
	end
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

-- Webapp / profile window classes share a vendor prefix (`chrome-...`, `brave-...`).
local function class_matches(wcls, classes, order)
	if wcls == "" then
		return false
	end
	if classes[wcls] then
		return true
	end
	for _, token in ipairs(order) do
		if #token >= 4 and wcls:sub(1, #token + 1) == token .. "-" then
			return true
		end
	end
	return false
end

local function split_list(text, sep)
	local out = {}
	for item in tostring(text or ""):gmatch("[^" .. sep .. "]+") do
		local trimmed = item:gsub("^%s+", ""):gsub("%s+$", "")
		if trimmed ~= "" then
			table.insert(out, trimmed)
		end
	end
	return out
end

local function workspace_is_special(ws, name)
	if ws == nil or not ws.special then
		return false
	end
	local wsname = type(ws.name) == "string" and ws.name or ""
	return wsname == name or wsname == "special:" .. name
end

local function window_by_address(address)
	for _, w in ipairs(hl.get_windows({ mapped = true }) or {}) do
		if w.address == address then
			return w
		end
	end
	return nil
end

local function title_has_hint(w, hints)
	local title = type(w.title) == "string" and w.title:lower() or ""
	for _, hint in ipairs(hints) do
		if #hint >= 2 and title:find(hint, 1, true) ~= nil then
			return true
		end
	end
	return false
end

-- A browser window is titled after its active tab. Cycles tabs with Ctrl+Tab until the window
-- title carries one of `hints` (the playing track), so the window opens on the playing tab
-- whatever the browser. Stops on a match, after a full lap (leaving the original tab), when focus
-- moves elsewhere, or after `max_steps`.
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

-- Focuses the best window for a media/app source described by candidate window classes
-- (newline-separated), preferred title substrings (newline-separated), PIDs (commas) and an
-- optional special workspace name. A PID match covers browser webapps/multi-profile windows;
-- a title hint picks the right window/tab (e.g. the YouTube window) among the app's windows.
-- Waits for any exclusive panel layer to release the keyboard before focusing. With `tabs` set (a
-- tabbed browser) and no window already titled after the track, cycles tabs to the playing one.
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
		local title_hit = title_hits > 0
		if class_hit or pid_hit or title_hit then
			local score = 0
			if class_hit then
				score = score + 100
			end
			if pid_hit then
				score = score + 80
			end
			if title_hit then
				score = score + 60 + (title_hits - 1) * 10
			end
			if target_special ~= nil then
				if workspace_is_special(w.workspace, target_special) then
					score = score + 300
				end
			elseif not (w.workspace ~= nil and w.workspace.special) then
				score = score + 10
			end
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
