-- Unit tests for splitstack.lua layout logic
local registered_layout = nil
local last_dispatch = nil
local dispatches = {}
local executed_commands = {}

local orig_execute = os.execute
os.execute = function(cmd)
    table.insert(executed_commands, cmd)
    return true
end

local event_handlers = {}
local function fire_event(name, ...)
    for _, fn in ipairs(event_handlers[name] or {}) do
        fn(...)
    end
end

_G.hl = {
    layout = {
        register = function(name, layout)
            registered_layout = layout
        end
    },
    dispatch = function(cmd)
        last_dispatch = cmd
        table.insert(dispatches, cmd)
    end,
    dsp = {
        focus = function(arg)
            return { type = "focus", target = arg }
        end,
        window = {
            alter_zorder = function(arg)
                return { type = "alter_zorder", target = arg }
            end
        }
    },
    get_active_window = function()
        return nil
    end,
    on = function(name, fn)
        event_handlers[name] = event_handlers[name] or {}
        table.insert(event_handlers[name], fn)
    end
}

local script_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local splitstack = dofile(script_dir .. "../layouts/splitstack.lua")

local function assert_eq(actual, expected, msg)
    if actual ~= expected then
        error(string.format("Assertion failed: %s (expected %s, got %s)", msg or "", tostring(expected), tostring(actual)))
    end
end

-- Create mock targets and context
local function make_target(address, ws_id)
    return {
        window = {
            address = address,
            stable_id = address,
            workspace = { id = ws_id },
            active = false
        },
        place = function(self, box) end
    }
end

local t1 = make_target("0x1", 1)
local t2 = make_target("0x2", 1)
local t3 = make_target("0x3", 1)

local ctx = {
    targets = { t1, t2, t3 },
    area = { x = 0, y = 0, w = 1920, h = 1080 }
}

-- Recalculate initially
registered_layout.recalculate(ctx)

registered_layout.layout_msg(ctx, "history 1 0x2 0x1 0x3")

-- 1. Focus t2, then trigger split
t2.window.active = true
t1.window.active = false
t3.window.active = false
registered_layout.layout_msg(ctx, "split")

-- Window t2 is pinned on the right, but the last used stack window (t1) must be focused
assert_eq(last_dispatch.type, "focus", "split should dispatch focus")
assert_eq(last_dispatch.target.window.address, "0x1", "last used stack window should be focused after split")

-- Check pinned json was created
local f = io.open("/tmp/omarchy-splitstack-pinned.json", "r")
assert(f, "pinned json file should exist")
local content = f:read("*a")
f:close()
assert(content:find('"1":"0x2"'), "pinned json should record 0x2 on workspace 1")

-- 2. Triggering split again while already split must focus pinned window (0x2)
registered_layout.layout_msg(ctx, "split")
assert_eq(last_dispatch.type, "focus", "second split should dispatch focus")
assert_eq(last_dispatch.target.window.address, "0x2", "second split must focus the pinned window")
assert(executed_commands[#executed_commands] and executed_commands[#executed_commands]:find("selectAddress 0x2"),
    "second split should notify open-clients to select pinned slot via selectAddress")

-- 3. Cycle next should cycle through stack windows only (0x1 and 0x3), skipping pinned (0x2)
registered_layout.layout_msg(ctx, "cyclenext")
assert_eq(last_dispatch.target.window.address, "0x3", "cyclenext should advance to 0x3")
assert(executed_commands[#executed_commands] and executed_commands[#executed_commands]:find("selectAddress 0x3"),
    "cyclenext should notify open-clients to select slot of 0x3")

registered_layout.layout_msg(ctx, "cyclenext")
assert_eq(last_dispatch.target.window.address, "0x1", "cyclenext should wrap back to 0x1 without selecting 0x2")
assert(executed_commands[#executed_commands] and executed_commands[#executed_commands]:find("selectAddress 0x1"),
    "cyclenext wrapping should notify open-clients to select slot of 0x1")

registered_layout.layout_msg(ctx, "cycleprev")
assert_eq(last_dispatch.target.window.address, "0x3", "cycleprev should go back to 0x3")
assert(executed_commands[#executed_commands] and executed_commands[#executed_commands]:find("selectAddress 0x3"),
    "cycleprev should notify open-clients to select slot of 0x3")

-- 4. Unsplit
registered_layout.layout_msg(ctx, "unsplit")
local f2 = io.open("/tmp/omarchy-splitstack-pinned.json", "r")
local content2 = f2:read("*a")
f2:close()
assert(not content2:find('"0x2"'), "pinned json should clear pinned window on unsplit")

-- 4b. switch is a no-op when not split; toggle splits/unsplits.
last_dispatch = nil
registered_layout.layout_msg(ctx, "switch")
assert_eq(last_dispatch, nil, "switch must do nothing when not split")
for _, t in ipairs(ctx.targets) do t.window.active = (t.window.address == "0x2") end
registered_layout.layout_msg(ctx, "toggle")
assert(splitstack._state[1].split, "toggle should split when monocle")
assert_eq(splitstack._state[1].right, "0x2", "toggle pins the focused window")
local stack_top = splitstack._state[1].top
registered_layout.layout_msg(ctx, "switch")
assert_eq(last_dispatch.target.window.address, stack_top, "switch goes from the split window to the stack")
for _, t in ipairs(ctx.targets) do t.window.active = (t.window.address == stack_top) end
registered_layout.layout_msg(ctx, "switch")
assert_eq(last_dispatch.target.window.address, "0x2", "switch goes from the stack to the split window")
registered_layout.layout_msg(ctx, "toggle")
assert(not splitstack._state[1].split, "toggle should unsplit when split")
for _, t in ipairs(ctx.targets) do t.window.active = false end

local function shown(b) return b ~= nil and b.y < 2000 end

-- "visible none" hides the stack (bare desktop); "visible <addr>" restores.
local placements = {}
for _, t in ipairs(ctx.targets) do
    t.place = function(self, box) placements[self.window.address] = box end
end

registered_layout.layout_msg(ctx, "visible none")
registered_layout.recalculate(ctx)
assert_eq(splitstack._state[1].hidden_all, true, "visible none hides the stack")

placements = {}
registered_layout.layout_msg(ctx, "visible 0x2")
registered_layout.recalculate(ctx)
assert(shown(placements["0x2"]),
    "visible <addr> should restore the visible window on-screen")

-- A window opened while the desktop is shown ("visible none") must appear.
placements = {}
registered_layout.layout_msg(ctx, "visible none")
local t4 = make_target("0x4", 1)
t4.place = function(self, box) placements[self.window.address] = box end
table.insert(ctx.targets, t4)
registered_layout.recalculate(ctx)
assert(shown(placements["0x4"]),
    "a newly opened window must be placed on-screen after visible none")

-- "history" from the taskbar sets the focus history (most recent first), not the
-- window order; the window shown after the visible one closes is the next one in that history.
for _, t in ipairs(ctx.targets) do t.window.active = (t.window.address == "0x4") end
registered_layout.layout_msg(ctx, "visible 0x4")
registered_layout.recalculate(ctx)
registered_layout.layout_msg(ctx, "history 1 0x4 0x1 0x3")
local st = splitstack._state[1]
assert_eq(table.concat(st.order, ","), "0x1,0x2,0x3,0x4", "focus history must not change the window order")
assert_eq(table.concat(st.mru, ","), "0x4,0x1,0x3,0x2", "mru follows focus history")
registered_layout.layout_msg(ctx, "history 1 0X3 0xdead")
assert_eq(st.mru[1], "0x3", "history addresses are case-insensitive, unknown ones ignored")
assert_eq(#st.mru, 4, "history never drops known windows")

registered_layout.layout_msg(ctx, "history 1 0x4 0x1 0x3")
assert_eq(splitstack._state[1].top, "0x4", "0x4 is visible before closing")
table.remove(ctx.targets, 4) -- close the visible 0x4
registered_layout.recalculate(ctx)
assert_eq(st.top, "0x1", "after closing, the previous window in focus history is shown")

-- 5. Closing active window dispatches focus to the previous window in focus history
registered_layout.layout_msg(ctx, "history 1 0x1 0x3 0x2")
_G.hl.get_active_window = function() return { address = "0x1", stable_id = "0x1" } end
last_dispatch = nil
fire_event("window.close", { address = "0x1", stable_id = "0x1", workspace = { id = 1 } })
assert(last_dispatch, "closing active window should dispatch focus")
assert_eq(last_dispatch.target.window, "address:0x3", "focus must switch to the previous window in focus history")
assert_eq(st.top, "0x3", "st.top must be updated to the previous window in history")

-- Closing an inactive window must NOT change focus or st.top
last_dispatch = nil
fire_event("window.close", { address = "0x2", stable_id = "0x2", workspace = { id = 1 } })
assert_eq(last_dispatch, nil, "closing an inactive window must not dispatch focus")
assert_eq(st.top, "0x3", "st.top must remain unchanged when an inactive window closes")

-- 6. Empty slot selected while split: the pinned window keeps its right pane.
local w1, w2, w3 = make_target("0x71", 7), make_target("0x72", 7), make_target("0x73", 7)
local pl = {}
for _, t in ipairs({ w1, w2, w3 }) do
    t.place = function(self, b) pl[self.window.address] = b end
end
local ctx7 = { targets = { w1, w2, w3 }, area = { x = 0, y = 0, w = 1920, h = 1080 } }
registered_layout.recalculate(ctx7)
w1.window.active, w2.window.active, w3.window.active = false, true, false
_G.hl.get_active_window = function() return { address = "0x72", stable_id = "0x72" } end
registered_layout.layout_msg(ctx7, "split")
assert_eq(splitstack._state[7].right, "0x72", "0x72 is pinned on ws 7")

-- set_visible targets a workspace explicitly (not the focused monitor's one)
-- and forces a recalculation through set_prop.
local setprops = {}
_G.hl.dsp.window.set_prop = function(arg) table.insert(setprops, arg); return { type = "set_prop", target = arg } end
splitstack.set_visible(7, "none")
assert_eq(splitstack._state[7].hidden_all, true, "set_visible none hides ws 7")
assert_eq(splitstack._state[1].hidden_all and true or false, false, "set_visible must not touch other workspaces")
assert_eq(#setprops, 1, "set_visible forces a recalculation via set_prop")
assert(setprops[1].window:find("^address:0x7"), "set_prop targets a window on the same workspace")

pl = {}
registered_layout.recalculate(ctx7)
assert(shown(pl["0x72"]) and pl["0x72"].x > 0, "pinned window must stay visible in the right pane")
assert_eq(splitstack._state[7].hidden_all, true, "the stack stays hidden while the empty slot is selected")

splitstack.set_visible("7", "0X73")
assert_eq(splitstack._state[7].hidden_all, false, "set_visible <addr> unhides ws 7")
assert_eq(splitstack._state[7].top, "0x73", "set_visible <addr> shows that window (case-insensitive)")
pl = {}
registered_layout.recalculate(ctx7)
assert(shown(pl["0x73"]), "0x73 shown")

splitstack.set_visible(7, "0x72")
assert_eq(splitstack._state[7].top, "0x73", "selecting the pinned window keeps the stack's top")
splitstack.set_visible(99, "none") -- unknown workspace: no error
-- Second monitor (x = 1920): windows stay in that monitor's column.
local m2 = { make_target("0x81", 8), make_target("0x82", 8) }
local pm = {}
for _, t in ipairs(m2) do t.place = function(self, b) pm[self.window.address] = b end end
local ctx8 = { targets = m2, area = { x = 1920, y = 28, w = 1920, h = 1052 } }
_G.hl.get_active_window = function() return { address = "0x82", stable_id = "0x82" } end
registered_layout.recalculate(ctx8)
splitstack.set_visible(8, "0x82")
registered_layout.recalculate(ctx8)
assert(shown(pm["0x82"]) and pm["0x82"].x == 1920, "visible window on monitor 2")
splitstack.set_visible(8, "none")
registered_layout.recalculate(ctx8)
assert_eq(splitstack._state[8].hidden_all, true, "set_visible none hides the stack on monitor 2")

-- 7. Grouping, against a small model of Hyprland's groups: one layout target per
-- group, membership changes recalculate synchronously, and add() shows the added
-- window, taking focus along if the previously shown one had it.
local world = { windows = {}, active = nil, timers = {}, errors = {}, focus_log = {}, placed = {} }

local function fail(msg)
    table.insert(world.errors, msg)
    error(msg)
end

local function recalc_targets(ws)
    local targets, seen = {}, {}
    for _, w in ipairs(world.windows) do
        if w.workspace.id == ws and not w.floating and not (w.group and seen[w.group]) then
            if w.group then seen[w.group] = true end
            targets[#targets + 1] = {
                window = w.group and w.group.current or w,
                place = function(self, b) world.placed[self.window.address] = b end,
            }
        end
    end
    return targets
end

local function recalc(ws)
    local targets = recalc_targets(ws)
    world.placed = {}
    local c = { targets = targets, area = { x = 0, y = 0, w = 1000, h = 800 } }
    registered_layout.recalculate(c)
    return c
end

local function set_active(w)
    if w and w.group then w.group.current = w end
    if world.active == w then return end
    world.active = w
    table.insert(world.focus_log, w and w.address or "none")
    if w then fire_event("window.active", w) end
end

local function group_index(g, w)
    for i, m in ipairs(g.members) do if m == w then return i end end
end

local function new_group(first)
    local g = { members = { first }, size = 1, current = first, locked = false }
    function g:add(w, i)
        if group_index(self, w) then return end
        if self.locked then fail("add to a locked group") end
        if w.group then fail("add would bring along a whole group") end
        i = i or self.size + 1
        if i < 1 or i > self.size + 1 then fail("index out of range") end
        table.insert(self.members, i, w)
        self.size, w.group = self.size + 1, self
        local had_focus = world.active == self.current
        self.current = w
        if had_focus then set_active(w) end
        recalc(w.workspace.id)
    end
    function g:remove(w)
        local i = group_index(self, w) or fail("not a member")
        local cur = group_index(self, self.current)
        table.remove(self.members, i)
        self.size, w.group = self.size - 1, nil
        if (cur >= i and i > 1) or cur > self.size then cur = cur - 1 end
        self.current = self.members[math.max(cur, 1)]
        recalc(w.workspace.id)
    end
    first.group = g
    return g
end

local function lookup(selector)
    if type(selector) == "table" then return selector end
    for _, w in ipairs(world.windows) do
        if "address:" .. w.address == selector then return w end
    end
end

local run = {
    focus = function(a) set_active(lookup(a.window)) end,
    toggle = function(a)
        local w = lookup(a.window)
        if w.group then fail("toggle would dissolve the group") end
        new_group(w)
        recalc(w.workspace.id)
    end,
    active = function(a)
        local g = lookup(a.window).group
        local had_focus = world.active == g.current
        g.current = g.members[a.index]
        if had_focus then set_active(g.current) end
        recalc(g.current.workspace.id)
    end,
    lock = function(a) lookup(a.window).group.locked = a.action ~= "off" end,
    tag = function(a)
        local w = lookup(a.window)
        if w.group and w.group.current ~= w then fail("a hidden window is not restyled") end
        w.tags = a.tag:sub(1, 1) == "+" and { a.tag:sub(2) } or {}
    end,
    set_prop = function(a) recalc(lookup(a.window).workspace.id) end,
    workspace_move = function(a) world.workspace_move = a.workspace .. " to " .. a.monitor end,
    move = function(a)
        local w = lookup(a.window)
        local from, n = w.workspace.id, tonumber(a.workspace)
        local to = { id = n or -99, name = a.workspace }
        for _, m in ipairs(w.group and w.group.members or { w }) do
            m.workspace = to
            if world.active == m then world.active = nil end
        end
        recalc(from)
        recalc(to.id)
    end,
}
local function dsp(name) return function(arg) return { type = name, target = arg } end end
_G.hl.dsp.group = { toggle = dsp("toggle"), active = dsp("active"), lock = dsp("lock") }
_G.hl.dsp.window.set_prop = dsp("set_prop")
_G.hl.dsp.window.tag = dsp("tag")
_G.hl.dsp.window.move = dsp("move")
_G.hl.dsp.workspace = { move = dsp("workspace_move") }
_G.hl.dispatch = function(cmd) run[cmd.type](cmd.target) end
_G.hl.get_active_window = function() return world.active end
_G.hl.get_window = lookup
_G.hl.get_windows = function() return world.windows end
_G.hl.timer = function(fn) table.insert(world.timers, fn) end

local function settle()
    for _ = 1, 20 do
        if #world.timers == 0 then break end
        local due = world.timers
        world.timers = {}
        for _, fn in ipairs(due) do fn() end
    end
    assert_eq(#world.timers, 0, "group sync must settle")
    assert_eq(world.errors[1], nil, "group sync must not hit an error")
end

local function open(address, ws)
    local w = {
        address = address, stable_id = "id" .. address, workspace = { id = ws },
        floating = false, at = { x = 0, y = 0 }, size = { x = 1000, y = 800 },
    }
    table.insert(world.windows, w)
    recalc(ws)
    set_active(w)
    settle()
    return w
end

local function message(ws, msg)
    local c = recalc(ws)
    local err = registered_layout.layout_msg(c, msg)
    assert_eq(err, nil, msg)
    recalc(ws)
    settle()
end

local function members(w)
    if not w.group then return "none" end
    local out = {}
    for _, m in ipairs(w.group.members) do out[#out + 1] = m.address end
    return table.concat(out, ",")
end

local ga = open("0xa1", 20)
assert_eq(ga.group, nil, "a lone window needs no group")
local gb = open("0xa2", 20)
local gc = open("0xa3", 20)
assert_eq(members(gc), "0xa1,0xa2,0xa3", "stacked windows share one group in window order")
assert_eq(gc.group.current, gc, "the new window is the one shown")
assert_eq(world.active, gc, "grouping keeps the new window focused")

-- An activated hidden member is shown in place, inside its own monitor.
set_active(ga)
settle()
recalc(20)
assert_eq(world.placed["0xa1"].y, 0, "an activated member is shown in place")
assert_eq(members(ga), "0xa1,0xa2,0xa3", "activation keeps the group order")

-- Split takes the pinned window out, unsplit puts it back where it was.
set_active(gb)
settle()
message(20, "split")
assert_eq(gb.group, nil, "the pinned window leaves the group")
assert_eq(members(ga), "0xa1,0xa3", "the stack keeps its group")
recalc(20)
assert_eq(world.placed["0xa2"].x, 500, "pinned window fills the right pane")
assert_eq(world.placed["0xa1"].w, 500, "stack fills the left pane")
message(20, "unsplit")
assert_eq(members(gb), "0xa1,0xa2,0xa3", "unsplit restores the group order")

-- Reordering is invisible: same shown window, same focus, no focus events.
for _, shown_window in ipairs({ ga, gb, gc }) do
    for _, order in ipairs({ "3,1,2", "2,3,1", "1,2,3" }) do
        set_active(shown_window)
        settle()
        local ids, want = {}, {}
        for i in order:gmatch("%d") do
            ids[#ids + 1], want[#want + 1] = "id0xa" .. i, "0xa" .. i
        end
        splitstack._state[20].order = ids
        world.focus_log = {}
        recalc(20)
        settle()
        assert_eq(members(ga), table.concat(want, ","), "group follows the window order")
        assert_eq(ga.group.current, shown_window, "reordering keeps the shown window")
        assert_eq(world.active, shown_window, "reordering keeps focus")
        assert_eq(#world.focus_log, 0, "reordering must not move focus even briefly")
    end
end

-- A sync while another monitor has focus must not steal it.
local other = open("0xb1", 21)
splitstack._state[20].order = { "id0xa2", "id0xa1", "id0xa3" }
world.focus_log = {}
recalc(20)
settle()
assert_eq(members(ga), "0xa2,0xa1,0xa3", "an unfocused workspace is reordered too")
assert_eq(world.active, other, "reordering an unfocused workspace keeps focus")
assert_eq(#world.focus_log, 0, "no focus change on the other workspace")
splitstack.set_visible(20, "0xa1")
assert_eq(ga.group.current, ga, "set_visible shows the window right away")
assert_eq(world.active, other, "set_visible alone does not take focus")

-- A locked group would refuse new windows.
set_active(ga)
settle()
ga.group.locked = true
local gd = open("0xa4", 20)
assert_eq(members(gd), "0xa2,0xa1,0xa3,0xa4", "a new window joins a locked group")
assert_eq(gd.group.locked, false, "the stack's group never stays locked")

-- auto_group adds a window without a new layout target; focus reveals it.
local ge = { address = "0xa5", stable_id = "id0xa5", workspace = { id = 20 }, floating = false }
table.insert(world.windows, ge)
table.insert(gd.group.members, 5, ge)
gd.group.size, ge.group = 5, gd.group
set_active(ge)
settle()
assert_eq(splitstack._state[20].top, "id0xa5", "an auto-grouped window is adopted")
assert_eq(members(ge), "0xa2,0xa1,0xa3,0xa4,0xa5", "an auto-grouped window goes last")

-- Clicks go to the shown member, not to a hidden one in the same place.
ge.at, ge.size = ga.at, ga.size
_G.hl.get_cursor_pos = function() return { x = 10, y = 10 } end
_G.hl.get_monitor_at_cursor = function() return { active_workspace = { id = 20 } } end
world.active = nil
executed_commands = {}
splitstack._on_tray_click()
assert(executed_commands[1] and executed_commands[1]:find("trayClickOff 0xa5", 1, true), "click selects the shown member")

splitstack.ungroup("0xa1")
assert_eq(ga.group, nil, "ungroup takes one window out")
assert_eq(members(ge), "0xa2,0xa3,0xa4,0xa5", "ungroup leaves the rest grouped")
settle()

-- Show desktop moves the stack to a special workspace and back, as one group.
local ha, hb, hc = open("0xc1", 22), open("0xc2", 22), open("0xc3", 22)
local function on_ws(w, ws) return w.workspace.id == ws end
splitstack.set_visible(22, "none")
settle()
for _, w in ipairs({ ha, hb, hc }) do
    assert_eq(w.workspace.name, "special:splitstack-22", w.address .. " is hidden")
end
assert_eq(members(ha), "0xc1,0xc2,0xc3", "hiding keeps the group and its order")
assert_eq(#splitstack._state[22].order, 3, "hidden windows stay in the layout order")
splitstack.set_visible(22, "0xc2")
settle()
for _, w in ipairs({ ha, hb, hc }) do assert(on_ws(w, 22), w.address .. " is back") end
assert_eq(members(ha), "0xc1,0xc2,0xc3", "restoring keeps the group and its order")
assert_eq(ha.group.current, hb, "restoring shows the chosen window")

-- The pinned window keeps its pane, and the split survives.
set_active(hc)
settle()
message(22, "split")
splitstack.set_visible(22, "none")
settle()
recalc(22)
assert(on_ws(hc, 22) and not on_ws(ha, 22) and not on_ws(hb, 22), "only the stack hides while split")
assert_eq(world.placed["0xc3"].x, 500, "the pinned window stays in the right pane")
splitstack.set_visible(22, "0xc1")
settle()
assert_eq(splitstack._state[22].split, true, "the split survives show desktop")
assert_eq(members(ha), "0xc1,0xc2", "the stack is grouped again")
assert_eq(hc.group, nil, "the pinned window stays out of the group")
set_active(hc)
settle()
message(22, "unsplit")

-- A new window brings the stack back and is the one shown.
splitstack.set_visible(22, "none")
settle()
local hd = open("0xc4", 22)
assert(on_ws(ha, 22), "a new window restores the stack")
assert_eq(members(hd), "0xc1,0xc2,0xc3,0xc4", "the new window joins the restored stack")
assert_eq(hd.group.current, hd, "the new window is shown")

-- An app activating its hidden window brings the stack back in place.
splitstack.set_visible(22, "none")
settle()
set_active(hb)
settle()
assert(on_ws(hb, 22) and on_ws(ha, 22), "activation restores the stack")
assert_eq(world.active, hb, "the activated window keeps focus")
assert_eq(hb.group.current, hb, "the activated window is shown")

-- Closing a hidden window leaves focus alone.
splitstack.set_visible(22, "none")
settle()
set_active(other)
settle()
world.focus_log = {}
hd.group:remove(hd)
for i, w in ipairs(world.windows) do if w == hd then table.remove(world.windows, i) break end end
fire_event("window.close", hd)
settle()
assert_eq(#world.focus_log, 0, "closing a hidden window does not move focus")
assert(not on_ws(ha, 22), "the rest stays hidden")

-- A config reload forgets the state while the stack is hidden.
splitstack._state[22] = nil
splitstack.set_visible(22, "0xc3")
settle()
assert(on_ws(ha, 22) and on_ws(hc, 22), "restoring works after a config reload")
assert_eq(ha.group.current, hc, "the chosen window is shown after a reload")

-- An emptied workspace is destroyed; restoring recreates it on its old monitor.
assert_eq(world.workspace_move, nil, "an existing workspace stays on its monitor")
for _, w in ipairs({ ha, hb, hc }) do w.monitor = { name = "HDMI-A-1" } end
splitstack.set_visible(22, "none")
settle()
for _, w in ipairs({ ha, hb, hc }) do w.monitor = { name = "DP-1" } end
local get_workspace = _G.hl.get_workspace
_G.hl.get_workspace = function() return nil end
splitstack.set_visible(22, "0xc1")
_G.hl.get_workspace = get_workspace
settle()
assert(on_ws(ha, 22), "restoring works after the workspace was destroyed")
assert_eq(world.workspace_move, "22 to HDMI-A-1", "the recreated workspace returns to its monitor")

-- The taskbar slots decide the group order.
local da, db, dc = open("0xd1", 23), open("0xd2", 23), open("0xd3", 23)
settle()
set_active(db)
settle()
world.focus_log = {}
splitstack.set_order(23, "0xD3 0xd1 0xd2")
settle()
assert_eq(members(da), "0xd3,0xd1,0xd2", "the group follows the slot order")
assert_eq(da.group.current, db, "a new slot order keeps the shown window")
assert_eq(world.active, db, "a new slot order keeps focus")
assert_eq(#world.focus_log, 0, "a new slot order must not move focus")

splitstack.set_order(23, "0xd2 0xdead")
settle()
assert_eq(members(da), "0xd2,0xd3,0xd1", "unlisted windows stay last in their order")

splitstack.set_order(23, "0xd4 0xd1 0xd2 0xd3")
settle()
local dd = open("0xd4", 23)
settle()
assert_eq(members(dd), "0xd4,0xd1,0xd2,0xd3", "an order sent before the window opened applies to it")
assert_eq(world.active, dd, "the new window keeps focus")

message(23, "split")
settle()
splitstack.set_order(23, "0xd3 0xd4 0xd2 0xd1")
settle()
assert_eq(members(dd), "none", "the pinned window stays out of the group")
assert_eq(members(da), "0xd3,0xd2,0xd1", "the rest of the stack follows the slots")
message(23, "unsplit")
settle()
assert_eq(members(da), "0xd3,0xd4,0xd2,0xd1", "unsplit puts the window back at its slot")

local elsewhere = open("0xe1", 24)
settle()
world.focus_log = {}
splitstack.set_order(23, "0xd1 0xd2 0xd3 0xd4")
settle()
assert_eq(members(da), "0xd1,0xd2,0xd3,0xd4", "an unfocused workspace follows its slots too")
assert_eq(world.active, elsewhere, "reordering an unfocused workspace leaves focus alone")
assert_eq(#world.focus_log, 0, "no focus change for an unfocused workspace")

splitstack.set_visible(23, "none")
settle()
splitstack.set_order(23, "0xd4 0xd3 0xd2 0xd1")
settle()
splitstack.set_visible(23, "0xd1")
settle()
assert_eq(members(da), "0xd4,0xd3,0xd2,0xd1", "an order sent while hidden applies on restore")
splitstack.set_order(99, "0xd1")
assert_eq(splitstack._state[99], nil, "an order for an unknown workspace creates no state")

-- 8. The split window is tagged, and the tag's rule colors its border.
local function tagged()
    local out = {}
    for _, w in ipairs(world.windows) do
        if w.tags and w.tags[1] then out[#out + 1] = w.address .. ":" .. table.concat(w.tags, "+") end
    end
    return table.concat(out, ",")
end
local fa = open("0xf1", 25)
local fb = open("0xf2", 25)
message(25, "split")
assert_eq(tagged(), "0xf2:splitstack-split", "only the split window is tagged")
assert_eq(world.active, fa, "splitting focuses the stack")
message(25, "switch")
assert_eq(world.active, fb, "switch focuses the split window")
message(25, "switch")
assert_eq(world.active, fa, "switch goes back to the stack")
message(25, "unsplit")
assert_eq(tagged(), "", "unsplit removes the tag")
assert_eq(members(fa), "0xf1,0xf2", "unsplit groups the windows again")

-- 9. A config reload (a theme change) loads the layout from scratch and hands the
-- windows back one target at a time. The split must survive it.
local function reload(workspaces)
    for name in pairs(event_handlers) do event_handlers[name] = nil end
    world.timers = {}
    splitstack = dofile("layouts/splitstack.lua")
    for _, ws in ipairs(workspaces) do
        local all = recalc_targets(ws)
        for n = 1, #all do
            registered_layout.recalculate({
                targets = { table.unpack(all, 1, n) }, area = { x = 0, y = 0, w = 1000, h = 800 },
            })
        end
    end
    settle()
    for _, ws in ipairs(workspaces) do recalc(ws) end
end

local fc = open("0xf3", 25)
local ha = open("0x261", 26)
local hb = open("0x262", 26)
message(26, "split")
for _, pinned in ipairs({ fa, fc }) do -- the split window arrives first, then last
    set_active(pinned)
    settle()
    message(25, "split")
    set_active(fb)
    settle()
    local stack = members(fb)
    for _, workspaces in ipairs({ { 25, 26 }, { 26, 25 } }) do
        reload(workspaces)
        assert_eq(splitstack._state[25].right, pinned.stable_id, "a reload keeps the split")
        assert_eq(splitstack._state[26].right, hb.stable_id, "a reload keeps every workspace's split")
        assert_eq(members(fb), stack, "a reload keeps the stack")
        assert_eq(fb.group.current, fb, "a reload keeps the shown stack window")
        assert_eq(world.active, fb, "a reload keeps the focus")
        assert_eq(#pinned.tags + #hb.tags, 2, "a reload keeps the tags")
    end
    message(25, "unsplit")
    recalc(25)
    settle()
    assert_eq(splitstack._state[25].split, false, "a restored split can be undone")
    assert_eq(#pinned.tags, 0, "undoing a restored split removes the tag")
end

-- With the desktop shown, the stack is still hidden after the reload.
splitstack.set_visible(26, "none")
settle()
reload({ 26 })
assert_eq(splitstack._state[26].right, hb.stable_id, "a reload keeps the split while the desktop is shown")
assert_eq(ha.workspace.name, "special:splitstack-26", "a reload keeps the stack hidden")
splitstack.set_visible(26, "0x261")
settle()
assert_eq(ha.workspace.id, 26, "the hidden stack comes back after a reload")

local lone = open("0x271", 27)
lone.tags = { "splitstack-split" }
reload({ 27 })
assert_eq(#lone.tags, 0, "a lone window loses a leftover tag")
open("0x272", 27)
assert_eq(splitstack._state[27].split, false, "a removed leftover tag never splits later")

local rules = {}
_G.hl.window_rule = function(rule) rules[#rules + 1] = rule end
splitstack.set_split_color("F7CF7A")
splitstack.set_split_color("f7cf7a")
splitstack.set_split_color("nope")
assert_eq(#rules, 1, "only a new valid color changes the rule")
assert_eq(rules[1].border_color, "rgb(f7cf7a)", "the rule uses the color")
assert_eq(rules[1].match.tag, "splitstack-split", "the rule matches the split window's tag")

print("All splitstack layout tests passed successfully!")
