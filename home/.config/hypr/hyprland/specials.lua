-- Special workspaces, one app each, started when opened empty; `key` toggles it
-- with SUPER + SHIFT. Chosen with apply-apps (apps/apps.lua via hyprland/util.lua).

local util = require("hyprland.util")
local specials = util.apps.specials

-- A window opened over a special workspace goes to the one under it. Its app's own stay,
-- by its class below or alone there as it starts; so do dialogs, which float.
hl.window_rule({
	name = "new-windows-under-specials",
	match = { workspace = "s[true] w[1-9999]", float = false },
	workspace = "r+0",
	tag = "+under-special",
})

for name, app in pairs(specials) do
	local ws = "special:" .. name
	hl.workspace_rule({ workspace = ws, gaps_out = 48 })
	if app.class then
		hl.window_rule({ match = { class = app.class, title = app.title }, workspace = ws })
	end
end

local function name_of(ws)
	if ws == nil or type(ws.name) ~= "string" then
		return ""
	end
	return (ws.name:gsub("^special:", ""))
end

-- Convert common Hyprland regexes from apps.lua (`com\.t3tools\.T3Code`, `.*-foo\.bar_.*`)
-- into a Lua pattern so we can recognize an app window moved onto a regular workspace.
local function pcre_to_lua(pat)
	local out = {}
	local i, n = 1, #pat
	while i <= n do
		local c = pat:sub(i, i)
		if c == "\\" and i < n then
			local nxt = pat:sub(i + 1, i + 1)
			table.insert(out, (nxt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")))
			i = i + 2
		elseif c == "." then
			local nxt = pat:sub(i + 1, i + 1)
			if nxt == "*" or nxt == "+" or nxt == "?" then
				table.insert(out, "." .. nxt)
				i = i + 2
			else
				table.insert(out, ".")
				i = i + 1
			end
		elseif c == "^" or c == "$" then
			table.insert(out, c)
			i = i + 1
		else
			table.insert(out, (c:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")))
			i = i + 1
		end
	end
	return table.concat(out)
end

local function class_matches(w, app)
	if w == nil or app == nil or type(app.class) ~= "string" or app.class == "" then
		return false
	end
	local wclass = type(w.class) == "string" and w.class or ""
	return wclass ~= "" and wclass:find(pcre_to_lua(app.class)) ~= nil
end

local function matches_app(w, app)
	if w == nil or not w.mapped or not class_matches(w, app) then
		return false
	end
	if type(app.title) == "string" and app.title ~= "" then
		local wtitle = type(w.title) == "string" and w.title or ""
		if wtitle:find(pcre_to_lua(app.title)) == nil then
			return false
		end
	end
	return true
end

local function regular_workspace_id(ws, w)
	local m = (ws ~= nil and ws.monitor) or (w ~= nil and w.monitor) or nil
	local target = (m ~= nil and m.active_workspace) or hl.get_active_workspace()
	if target ~= nil and not target.special and target.id ~= nil then
		return target.id
	end
	return nil
end

local function has_special_window(name)
	for _, w in ipairs(hl.get_windows({ workspace = "special:" .. name }) or {}) do
		if w.mapped then
			return true
		end
	end
	return false
end

local function find_regular_window(name)
	local app = specials[name]
	if app == nil or type(app.class) ~= "string" or app.class == "" then
		return nil
	end
	for _, w in ipairs(hl.get_windows() or {}) do
		if w.workspace ~= nil and not w.workspace.special and matches_app(w, app) then
			return w
		end
	end
	return nil
end

local function has_exclusive_layer()
	for _, l in ipairs(hl.get_layers() or {}) do
		if l.keyboard_interactivity == 1 then
			return true
		end
	end
	return false
end

-- Opening a special while an exclusive Quickshell panel is up lets the panel close via
-- `activespecial`, but Hyprland's refocusLastWindow can immediately pull focus back to the
-- underlying workspace window and bounce the special shut (e.g. cursor over the bar).
-- Once no exclusive layer holds the keyboard, ensure `name` stays open and focused.
local function settle_open(name, tries)
	tries = tries or 30
	if has_exclusive_layer() then
		if tries > 0 then
			hl.timer(function()
				settle_open(name, tries - 1)
			end, { timeout = 10, type = "oneshot" })
		end
		return
	end
	local showing = hl.get_active_special_workspace()
	if showing == nil or name_of(showing) ~= name then
		hl.dispatch(hl.dsp.workspace.toggle_special(name))
		return
	end
	local active = hl.get_active_window()
	if active == nil or active.workspace == nil or not active.workspace.special or name_of(active.workspace) ~= name then
		for _, w in ipairs(hl.get_windows({ workspace = "special:" .. name }) or {}) do
			if w.mapped then
				hl.dispatch(hl.dsp.focus({ window = w }))
				return
			end
		end
	end
end

-- Moving a hidden special workspace onto a different monitor would animate its windows
-- diagonally from the old monitor's coordinates while specialWorkspaceIn slides vertically.
-- Suppress per-window move/resize animation across the monitor handoff so only the slide runs.
local function suppress_cross_monitor_window_anim(name, target_mon)
	if target_mon == nil then
		return
	end
	local moved = {}
	for _, w in ipairs(hl.get_windows({ workspace = "special:" .. name }) or {}) do
		if w.mapped and (w.monitor == nil or w.monitor.name ~= target_mon.name) then
			hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = "1", window = w }))
			table.insert(moved, w)
		end
	end
	if moved[1] ~= nil then
		hl.timer(function()
			for _, w in ipairs(moved) do
				if w.address ~= nil then
					hl.dispatch(hl.dsp.window.set_prop({ prop = "no_anim", value = "unset", window = w }))
				end
			end
		end, { timeout = 100, type = "oneshot" })
	end
end

-- Hiding one over an empty workspace leaves the keyboard on its window, and the next
-- panel to close brings it back, unless the cursor is over no surface: for that moment, it is.
-- If `monitor_name` currently shows `name`, focus it first so toggle_special hides it there
-- instead of pulling the special onto another focused monitor.
local function toggle(name, monitor_name)
	if monitor_name ~= nil and monitor_name ~= "" then
		local target = hl.get_monitor(monitor_name)
		local on_target = target ~= nil and target.active_special_workspace or nil
		if target ~= nil and on_target ~= nil and name_of(on_target) == name and not target.focused then
			hl.dispatch(hl.dsp.focus({ monitor = target.name }))
		end
	end
	local showing = hl.get_active_special_workspace()
	local ws = hl.get_active_workspace()
	local opening = showing == nil or name_of(showing) ~= name
	if opening and not has_special_window(name) then
		local existing = find_regular_window(name)
		if existing ~= nil then
			if showing ~= nil then
				hl.dispatch(hl.dsp.workspace.toggle_special(name_of(showing)))
			end
			hl.dispatch(hl.dsp.focus({ window = existing }))
			return
		end
	end
	local exclusive = opening and has_exclusive_layer()
	if opening or ws == nil or ws.windows > 0 then
		if opening then
			suppress_cross_monitor_window_anim(name, ws and ws.monitor or nil)
		end
		hl.dispatch(hl.dsp.workspace.toggle_special(name))
		if exclusive then
			settle_open(name)
		end
		return
	end
	local at, m = hl.get_cursor_pos(), ws.monitor
	if at == nil or m == nil then
		hl.dispatch(hl.dsp.workspace.toggle_special(name))
		return
	end
	local mw, mh = util.logical_size(m)
	hl.dispatch(hl.dsp.cursor.move({ x = m.x + mw / 2, y = m.y + mh / 2 }))
	hl.dispatch(hl.dsp.workspace.toggle_special(name))
	hl.dispatch(hl.dsp.cursor.move({ x = at.x, y = at.y }))
end

-- Shown, and left so if it already is.
local function show(name)
	local showing = hl.get_active_special_workspace()
	if showing == nil or name_of(showing) ~= name then
		toggle(name)
	end
end

-- A swipe skips hide_special_on_workspace_change (hyprland.lua): the special goes as with the keys.
hl.on("workspace.active", function(ws)
	if ws == nil or ws.id == nil then
		return
	end
	local showing, current = hl.get_active_special_workspace(), hl.get_active_workspace()
	if showing ~= nil and current ~= nil and current.id ~= nil and current.id == ws.id then
		toggle(name_of(showing))
	end
end)

local LAUNCH_GRACE_MS = 3000
local launching = {}

-- Hyprland opens it there in the background: the special goes and the window takes the
-- focus, once the opening is done (that hands the focus back first). The rule's tag is
-- only there this early.
hl.on("window.open_early", function(w)
	if w == nil then
		return
	end
	local m = w.monitor
	local showing = m and m.active_special_workspace
	if w.workspace == nil or w.workspace.special or showing == nil then
		return
	end
	local moved = false
	for _, tag in ipairs(w.tags or {}) do
		moved = moved or tag:find("^under%-special") ~= nil
	end
	if not moved then
		return
	end
	local showing_name = name_of(showing)
	if showing_name == "" or launching[showing_name] ~= nil then
		return
	end
	hl.timer(function()
		if w.mapped and w.address ~= nil then
			toggle(showing_name)
			hl.dispatch(hl.dsp.focus({ window = w }))
		end
	end, { timeout = 1, type = "oneshot" })
end)

-- Cold-starting a Chromium/Ardia webapp on an empty special workspace (w[0]) can
-- restore main browser windows before new-windows-under-specials (w[1-9999]) applies.
-- Route any non-matching tiled window silently to the regular workspace underneath;
-- match class only (not title) so Firefox webapps stay while their page title loads,
-- and leave empty initial classes and floating dialogs alone.
local evicting = false
hl.on("window.open", function(w)
	if evicting or w == nil or w.floating or w.address == nil then
		return
	end
	local ws = w.workspace
	if ws == nil or not ws.special then
		return
	end
	local app = specials[name_of(ws)]
	if app == nil or type(app.class) ~= "string" or app.class == "" then
		return
	end
	local wclass = type(w.class) == "string" and w.class or ""
	if wclass == "" or class_matches(w, app) then
		return
	end
	local target_id = regular_workspace_id(ws, w)
	if target_id == nil then
		return
	end
	evicting = true
	hl.dispatch(hl.dsp.window.move({ workspace = target_id, window = w, follow = false }))
	evicting = false
end)

-- A special workspace opened empty starts its app. The event comes once the
-- workspace is set up, so one that a window was sent to is not empty.
hl.on("workspace.created", function(ws)
	if ws == nil or not ws.special or not ws.is_empty then
		return
	end
	local name = name_of(ws)
	local app = name ~= "" and specials[name] or nil
	if app == nil or find_regular_window(name) ~= nil then
		return
	end
	if type(app.class) == "string" and app.class ~= "" then
		local token = (launching[name] or 0) + 1
		launching[name] = token
		hl.timer(function()
			if launching[name] == token then
				launching[name] = nil
			end
		end, { timeout = LAUNCH_GRACE_MS, type = "oneshot" })
	end
	hl.exec_cmd(app.exe)
end)

local function last_special()
	local last
	for _, w in ipairs(hl.get_windows()) do
		local age = w.focus_history_id
		if w.workspace ~= nil and w.workspace.special and age ~= nil and age >= 0 then
			if last == nil or age < last.focus_history_id then
				last = w
			end
		end
	end
	return last and name_of(last.workspace) or nil
end

-- Hides the showing special workspace, or brings back the most recently focused one.
local function toggle_last()
	local showing = hl.get_active_special_workspace()
	if showing ~= nil then
		toggle(name_of(showing))
		return
	end
	local name = last_special()
	if name ~= nil then
		toggle(name)
	end
end

-- Three fingers up bring back the special workspace used last, down put away
-- the one that is showing.
hl.gesture({
	fingers = 3,
	direction = "up",
	action = function()
		if hl.get_active_special_workspace() ~= nil then
			return
		end
		local name = last_special()
		if name ~= nil then
			toggle(name)
		end
	end,
})

hl.gesture({
	fingers = 3,
	direction = "down",
	action = function()
		local ws = hl.get_active_special_workspace()
		if ws ~= nil then
			toggle(name_of(ws))
		end
	end,
})

return { list = specials, toggle = toggle, show = show, toggle_last = toggle_last }
