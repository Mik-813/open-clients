-- splitstack.lua — a "monocle + master" custom layout for Hyprland (Lua config, 0.55+)
--
--   * Default: every window fills the whole work area (monocle).
--   * toggle  (SUPER+Z): split if monocle, unsplit if split.
--   * split   (not split yet): a pane opens on the right and takes the focused
--             window. All the other windows stack on the left, each filling the left pane.
--   * split / focuspinned (SUPER+Y, already split): focus the pinned (right) window.
--   * unsplit: back to full-screen monocle.
--   * With fewer than two windows the split always resolves by itself.
--
-- Register: require("splitstack") somewhere in hyprland.lua, then
--           hl.config({ general = { layout = "lua:splitstack" } })

local M = {}

local cfg = {
    ratio = 0.5,  -- width of the LEFT pane when split (0.1 .. 0.9)
    -- Hyprland hit-tests overlapping tiled windows bottom-most first, so stacked
    -- windows that share one box make the mouse pick (and raise) the wrong one.
    -- With park = true only the visible window of each pane occupies it; the rest
    -- are moved off-screen. Set park = false to get the old overlapping behaviour.
    park  = true,
}

-- Parked windows go straight below their own monitor: Hyprland assigns a
-- window to the nearest monitor, so parking left of x=0 made focusing one
-- move monitor focus to the leftmost output. X11 coordinates are int16, so
-- keep it comfortably inside +-32767.
local PARK_OFFSET = 24000

function M.setup(user)
    for k, v in pairs(user or {}) do cfg[k] = v end
end

---------------------------------------------------------------------------
-- State. The layout API hands us a fresh target list on every recalculate
-- and remembers nothing, so everything persistent lives here, keyed by
-- workspace id and (inside) by window stable_id.
---------------------------------------------------------------------------
-- st = {
--   split = bool,
--   right = id|nil,   window in the right pane (only while split)
--   top   = id|nil,   window currently visible in the left pane / monocle
--   order = {ids},    window order = the taskbar's focus history, most recent
--                     first (pushed via the "history" message)
--   mru   = {ids},    most recently focused first
--   addr  = {addr=id}, address -> id, rebuilt on every refresh
--   set   = {id=true},
--   ratio = number|nil
-- }
local S = {}

local function state(key)
    if not S[key] then
        S[key] = { split = false, order = {}, mru = {}, set = {} }
    end
    return S[key]
end

local function win_id(w)
    if not w then return nil end
    return w.stable_id or w.address
end

local function addr_for_id(st, id)
    if not st or id == nil then return nil end
    if st.id_to_addr and st.id_to_addr[id] then return st.id_to_addr[id] end
    if st.addr then
        for a, aid in pairs(st.addr) do
            if aid == id then return a end
        end
    end
    if type(id) == "string" and id:sub(1, 2):lower() == "0x" then return id end
    return nil
end

local function target_id(t) return win_id(t.window) end

local function index_of(list, id)
    for i, v in ipairs(list) do
        if v == id then return i end
    end
end

local function touch(st, id)
    local i = index_of(st.mru, id)
    if i then table.remove(st.mru, i) end
    table.insert(st.mru, 1, id)
end

local function first_mru(st, pred)
    for _, id in ipairs(st.mru) do
        if pred(id) then return id end
    end
end

-- All targets of one recalculate belong to one workspace.
local function ws_key(ctx)
    for _, t in ipairs(ctx.targets) do
        local w = t.window
        if w then
            local ok, id = pcall(function() return w.workspace.id end)
            if ok and id ~= nil then return id end
        end
    end
end

local function active_id(ctx)
    if hl.get_active_window then
        local ok, w = pcall(hl.get_active_window)
        if ok and w then return win_id(w) end
    end
    for _, t in ipairs(ctx.targets) do
        if t.window and t.window.active then return target_id(t) end
    end
end

local function focus(target)
    if target and target.window then
        hl.dispatch(hl.dsp.focus({ window = target.window }))
    end
end

-- Tiled windows in the same pane overlap; focus normally raises, but after a
-- swap the window that moved into the stack may not be focused, so raise it.
local function raise(target)
    if cfg.park then return end -- nothing overlaps when parking
    if target and target.window then
        pcall(function()
            hl.dispatch(hl.dsp.window.alter_zorder({ mode = "top", window = target.window }))
        end)
    end
end

local function sync_pinned()
    local t = {}
    for key, st in pairs(S) do
        if st.split and st.right_address then
            t[tostring(key)] = st.right_address
        end
    end
    pcall(function()
        local f = io.open("/tmp/omarchy-splitstack-pinned.json", "w")
        if f then
            local entries = {}
            for k, v in pairs(t) do
                table.insert(entries, string.format("%q:%q", k, v))
            end
            f:write("{" .. table.concat(entries, ",") .. "}\n")
            f:close()
        end
        os.execute("omarchy-shell mik.open-clients reloadPinned >/dev/null 2>&1 &")
    end)
end

---------------------------------------------------------------------------
-- Reconcile state with the live target list, auto-resolve the split.
---------------------------------------------------------------------------
local function refresh(ctx, st, aid, sync_active_top)
    local present = {}
    for _, t in ipairs(ctx.targets) do
        local id = target_id(t)
        if id ~= nil then present[id] = t end
    end

    -- prune closed windows
    local function keep(list)
        local out = {}
        for _, id in ipairs(list) do
            if present[id] then out[#out + 1] = id end
        end
        return out
    end
    st.order, st.mru = keep(st.order), keep(st.mru)
    st.addr = {}
    st.id_to_addr = {}
    for id, t in pairs(present) do
        if t.window and t.window.address then
            local a = tostring(t.window.address):lower()
            st.addr[a] = id
            st.id_to_addr[id] = tostring(t.window.address)
        end
    end
    st.set = {}
    for _, id in ipairs(st.order) do st.set[id] = true end

    -- register new windows (they are about to receive focus)
    local fresh = {}
    for _, t in ipairs(ctx.targets) do
        local id = target_id(t)
        if id ~= nil and not st.set[id] then
            st.set[id] = true
            st.order[#st.order + 1] = id
            touch(st, id)
            fresh[#fresh + 1] = id
        end
    end

    -- A map-time recalculate still reports the PREVIOUS window as active, so
    -- only trust `aid` on passes that did not add a window.
    -- A newly opened window must be visible even if the desktop was shown.
    if #fresh > 0 then st.hidden_all = false end

    local trust_active = (#fresh == 0 and aid ~= nil and present[aid] ~= nil)
    if trust_active then touch(st, aid) end

    -- Fewer than two windows: the split always resolves.
    local had_split = st.split
    local old_addr = st.right_address
    if #st.order < 2 then
        st.split, st.right, st.right_address = false, nil, nil
    elseif st.split and (st.right == nil or not present[st.right]) then
        -- The singular right-pane window closed: return to monocle instead
        -- of promoting another stacked window into the right pane.
        st.split, st.right, st.right_address = false, nil, nil
    elseif st.split and st.right and present[st.right] and present[st.right].window then
        st.right_address = present[st.right].window.address
    end
    if had_split ~= st.split or old_addr ~= st.right_address then
        sync_pinned()
    end

    local function in_stack(id) return not (st.split and id == st.right) end

    -- which window is visible in the left pane / monocle
    if #fresh > 0 then
        for i = #fresh, 1, -1 do
            if in_stack(fresh[i]) then st.top = fresh[i]; break end
        end
    elseif sync_active_top and trust_active and in_stack(aid) then
        -- Only command handlers should derive the visible stack member from
        -- get_active_window(). During ordinary relayouts that value can lag or
        -- refer to keyboard focus rather than the window the pointer selected.
        -- The window.active event handler is authoritative for focus changes.
        st.top = aid
    end
    if st.top == nil or not present[st.top] or not in_stack(st.top) then
        st.top = first_mru(st, in_stack)
    end

    return present
end

---------------------------------------------------------------------------
-- Geometry
---------------------------------------------------------------------------
local function box(x, y, w, h) return { x = x, y = y, w = w, h = h } end

local function place_all(ctx, st)
    local a = ctx.area
    local lw = math.floor(a.w * (st.ratio or cfg.ratio) + 0.5)
    for _, t in ipairs(ctx.targets) do
        local id = target_id(t)
        local in_right = st.split and id ~= nil and id == st.right

        -- Selected taskbar slot is empty: park everything so the desktop shows,
        -- except the pinned window, which keeps its right pane.
        if st.hidden_all and in_right then
            t:place(box(a.x + lw, a.y, a.w - lw, a.h))
        elseif st.hidden_all then
            t:place(box(a.x, a.y + PARK_OFFSET, a.w, a.h))
        else
        local pane
        if not st.split then
            pane = box(a.x, a.y, a.w, a.h)           -- monocle: whole area
        elseif in_right then
            pane = box(a.x + lw, a.y, a.w - lw, a.h) -- right pane
        else
            pane = box(a.x, a.y, lw, a.h)            -- left pane (stack)
        end

        -- Only one window per pane is visible. The others are parked off-screen
        -- (same size, so apps are not resized) so the pointer can't land on them.
        local hidden = cfg.park and st.top ~= nil and id ~= nil
            and not in_right and id ~= st.top
        if hidden then
            t:place(box(pane.x, pane.y + PARK_OFFSET, pane.w, pane.h))
        else
            t:place(pane)
        end
        end
    end
end

---------------------------------------------------------------------------
-- Layout messages: hl.dsp.layout("<msg>")
---------------------------------------------------------------------------

-- "history <ws> <addr>...": the taskbar's focus history, most recent first.
-- It becomes both the window order and the MRU used to pick the window shown
-- after the visible one closes. Unknown windows keep their relative order.
local function set_history(arg)
    local words = {}
    for w in arg:gmatch("%S+") do words[#words + 1] = w end
    local key = tonumber(table.remove(words, 1))
    local st = key ~= nil and S[key] or nil
    if not st then return end
    local ids, seen = {}, {}
    local function add(id)
        if id ~= nil and st.set[id] and not seen[id] then
            seen[id] = true
            ids[#ids + 1] = id
        end
    end
    for _, a in ipairs(words) do add(st.addr and st.addr[a:lower()]) end
    for _, id in ipairs(st.mru) do add(id) end
    for _, id in ipairs(st.order) do add(id) end
    local order = {}
    for i, id in ipairs(ids) do order[i] = id end
    st.mru, st.order = ids, order
end
local function on_message(ctx, msg)
    local head, rest = tostring(msg):match("^%s*(%S+)%s*(.-)%s*$")
    if head == "history" then return set_history(rest) end
    local key = ws_key(ctx)
    if key == nil then return end
    local st = state(key)
    local aid = active_id(ctx)
    local cmd, arg = tostring(msg):match("^%s*(%S+)%s*(.-)%s*$")

    -- A deferred "refresh" is requested by window.active. Do not then
    -- overwrite the event's window choice with a possibly stale active id.
    local sync_active_top = cmd ~= "refresh"
    local present = refresh(ctx, st, sync_active_top and aid or nil, sync_active_top)

    if cmd == "toggle" then
        cmd = st.split and "unsplit" or "split"
    elseif cmd == "focuspinned" then
        if not st.split then return end
        cmd = "split"
    end

    if cmd == "split" then
        if #st.order < 2 then return end
        if not st.split then
            -- open the right pane with the focused window (it becomes "pinned")
            st.split = true
            st.right = (aid ~= nil and present[aid]) and aid or st.mru[1]
            if present[st.right] and present[st.right].window then
                st.right_address = present[st.right].window.address
            end
            -- focus the first stack window instead of keeping focus on the pinned one
            local first_in_stack = nil
            for _, id in ipairs(st.order) do
                if id ~= st.right then
                    first_in_stack = id
                    break
                end
            end
            st.top = first_in_stack or first_mru(st, function(id) return id ~= st.right end)
            focus(present[st.top])
            sync_pinned()
            local stack_addr = (present[st.top] and present[st.top].window and present[st.top].window.address) or (type(st.top) == "string" and st.top)
            if stack_addr then
                os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", stack_addr))
            end
        else
            -- already split: focus the pinned (right) window and select its taskbar slot
            focus(present[st.right])
            local addr = (present[st.right] and present[st.right].window and present[st.right].window.address) or st.right_address
            if addr then
                os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", addr))
            else
                os.execute("omarchy-shell -q mik.open-clients selectPinnedSlot >/dev/null 2>&1 &")
            end
        end

    elseif cmd == "unsplit" then
        if st.split then
            st.split, st.right, st.right_address = false, nil, nil
            -- the focused window is the one that should stay visible
            if aid ~= nil and present[aid] then st.top = aid end
            raise(present[st.top])
            sync_pinned()
            local addr = (present[st.top] and present[st.top].window and present[st.top].window.address) or (type(st.top) == "string" and st.top)
            if addr then
                os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", addr))
            end
        end

    elseif cmd == "cyclenext" or cmd == "cycleprev" then
        -- cycles through the windows of the left pane (all windows if not split)
        local ring = {}
        for _, id in ipairs(st.order) do
            if not (st.split and id == st.right) then ring[#ring + 1] = id end
        end
        if #ring == 0 then return end
        local i = index_of(ring, st.top) or 0
        local step = (cmd == "cyclenext") and 1 or -1
        local nxt = ring[((i - 1 + step) % #ring) + 1]
        st.top = nxt
        raise(present[nxt])
        focus(present[nxt])
        local addr = (present[nxt] and present[nxt].window and present[nxt].window.address) or (type(nxt) == "string" and nxt)
        if addr then
            os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", addr))
        end

    elseif cmd == "focus" then
        -- "focus l" / "focus r": jump between the two panes
        if not st.split then return end
        local d = arg:sub(1, 1)
        if d == "l" then
            focus(present[st.top])
            local addr = (present[st.top] and present[st.top].window and present[st.top].window.address) or (type(st.top) == "string" and st.top)
            if addr then
                os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", addr))
            end
        elseif d == "r" then
            focus(present[st.right])
            local addr = (present[st.right] and present[st.right].window and present[st.right].window.address) or st.right_address
            if addr then
                os.execute(string.format("omarchy-shell -q mik.open-clients selectAddress %s >/dev/null 2>&1 &", addr))
            end
        end

    elseif cmd == "ratio" then
        -- "ratio 0.6" sets, "ratio +0.05" / "ratio -0.05" nudges (left-pane width)
        local v = tonumber(arg)
        if not v then return "splitstack: ratio needs a number, e.g. 'ratio 0.6' or 'ratio +0.05'" end
        local first = arg:sub(1, 1)
        if first == "+" or first == "-" then v = (st.ratio or cfg.ratio) + v end
        st.ratio = math.max(0.1, math.min(0.9, v))

    elseif cmd == "visible" then
        -- "visible none": park every window so the bare desktop shows.
        -- "visible <addr>": clear the park and keep the given window visible.
        if arg == "none" or arg == "" then
            st.hidden_all = true
        else
            st.hidden_all = false
        end

    elseif cmd == "refresh" then
        -- nothing to do: refresh() above already synced state; Hyprland
        -- recalculates after this callback. Used by the focus watcher below.

    else
        return "splitstack: unknown message '" .. tostring(msg) .. "'"
    end
    -- Hyprland runs recalculate() itself after this callback returns.
end

---------------------------------------------------------------------------
-- Registration
---------------------------------------------------------------------------
hl.layout.register("splitstack", {
    recalculate = function(ctx)
        if #ctx.targets == 0 then return end
        local key = ws_key(ctx)
        if key == nil then
            for _, t in ipairs(ctx.targets) do
                local a = ctx.area
                t:place(box(a.x, a.y, a.w, a.h))
            end
            return
        end
        local st = state(key)
        -- Keep the visible member selected by window.active. Sampling the
        -- active window here can be stale during pointer/click focus changes
        -- and rotate the monocle stack by one window.
        refresh(ctx, st, nil, false)
        place_all(ctx, st)
    end,
    layout_msg = on_message,
})

-- Placement depends on which window is visible, so when focus lands on a stack
-- window that is currently parked (alt-tab via a native dispatcher, a window
-- asking for attention, ...) bring it into the pane by asking for a relayout.
local BUILTIN = { dwindle = true, master = true, monocle = true, scrolling = true }

-- False once the workspace has clearly been switched to another layout.
local function layout_is_ours(key)
    if not hl.get_workspace then return true end
    local ok, ws = pcall(hl.get_workspace, key)
    if not ok or not ws then return false end
    local okl, tl = pcall(function() return ws.tiled_layout end)
    if not okl or type(tl) ~= "string" or tl == "" then return true end
    if tl:find("splitstack", 1, true) then return true end
    return not (BUILTIN[tl] or tl:sub(1, 4) == "lua:")
end

local pending = {}
local function request_relayout(key)
    if pending[key] or not hl.timer then return end
    pending[key] = true
    -- deferred so we never re-enter the compositor from inside its focus event
    hl.timer(function()
        pending[key] = nil
        pcall(function()
            if not layout_is_ours(key) then S[key] = nil; return end
            local aw = hl.get_active_workspace and hl.get_active_workspace()
            if aw and aw.id == key then
                hl.dispatch(hl.dsp.layout("refresh"))
            end
        end)
    end, { timeout = 1, type = "oneshot" })
end

hl.on("window.active", function(w)
    pcall(function()
        local id = win_id(w)
        if id == nil then return end
        for key, st in pairs(S) do
            if st.set[id] then
                touch(st, id)
                local in_stack = not (st.split and id == st.right)
                if in_stack and st.top ~= id then
                    st.top = id
                    request_relayout(key)
                end
            end
        end
    end)
end)

hl.on("window.close", function(w)
    pcall(function()
        local id = win_id(w)
        local addr = w and w.address and tostring(w.address):lower()
        if id == nil and addr == nil then return end

        local target_key = nil
        local ok_ws, ws = pcall(function() return w.workspace and w.workspace.id end)
        if ok_ws and ws ~= nil and S[ws] then
            target_key = ws
        else
            for key, st in pairs(S) do
                if (id and st.set[id]) or (addr and st.addr and st.addr[addr]) then
                    target_key = key
                    break
                end
            end
        end

        if target_key == nil then return end
        local st = S[target_key]
        if not st then return end

        local aw = hl.get_active_window and hl.get_active_window()
        local was_active = false
        if aw then
            local ok_aw, aw_addr = pcall(function() return aw.address and tostring(aw.address):lower() end)
            local ok_aw_id, aw_id = pcall(function() return win_id(aw) end)
            if (ok_aw and aw_addr and addr and aw_addr == addr) or (ok_aw_id and aw_id and id and aw_id == id) then
                was_active = true
            end
        end

        local is_right = st.split and ((id and st.right == id) or (addr and st.addr and st.addr[addr] == st.right))
        local is_top = (id and st.top == id) or (addr and st.addr and st.addr[addr] == st.top)
        local was_visible = is_right or is_top

        -- Prune closed window from st.order, st.mru, st.set
        local function prune(list)
            local out = {}
            for _, v in ipairs(list) do
                local match = (id and v == id)
                if not match and addr and st.addr and st.addr[addr] == v then
                    match = true
                end
                if not match then out[#out + 1] = v end
            end
            return out
        end

        st.order = prune(st.order)
        st.mru = prune(st.mru)
        if id then st.set[id] = nil end
        if addr and st.addr then
            local aid = st.addr[addr]
            if aid then st.set[aid] = nil end
        end

        if is_right then
            st.split, st.right, st.right_address = false, nil, nil
            sync_pinned()
        end

        if #st.order < 2 and st.split then
            st.split, st.right, st.right_address = false, nil, nil
            sync_pinned()
        end

        local active_ws = hl.get_active_workspace and hl.get_active_workspace()
        local is_active_workspace = not active_ws or (active_ws.id == target_key)

        -- If the closed window was active or visible on the active workspace,
        -- focus the next window in our focus history (st.mru) to prevent Hyprland's
        -- fallback from focusing the most recently created window instead.
        if is_active_workspace and (was_active or was_visible) and not st.hidden_all then
            local function in_stack(candidate)
                return not (st.split and candidate == st.right)
            end

            local nxt = first_mru(st, in_stack)
            if not nxt and st.split and st.right then
                nxt = st.right
            end

            if nxt then
                st.top = nxt
                local nxt_addr = addr_for_id(st, nxt)
                if nxt_addr then
                    hl.dispatch(hl.dsp.focus({ window = "address:" .. nxt_addr }))
                end
            end
        end
    end)
end)

-- Taskbar entry point: show the desktop ("none") or the given window on a
-- specific workspace. Unlike hl.dsp.layout(), which always targets the focused
-- monitor, this works for any workspace, so a panel on another monitor can't
-- disturb the focused one.
function M.set_visible(ws, arg)
    local st = S[tonumber(ws)]
    if not st then return end
    arg = tostring(arg or ""):lower()
    if arg == "none" or arg == "" then
        st.hidden_all = true
    else
        st.hidden_all = false
        local id = st.addr and st.addr[arg]
        if id ~= nil and not (st.split and id == st.right) then st.top = id end
    end
    -- setprop recalculates every monitor's active workspace, including this one.
    local addr = nil
    for a in pairs(st.addr or {}) do addr = a; break end
    if addr then
        pcall(function()
            hl.dispatch(hl.dsp.window.set_prop({ prop = "xray", value = "unset", window = "address:" .. addr }))
        end)
    end
end

---------------------------------------------------------------------------
-- Tray click-off: while the taskbar's tray slot is selected, a click inside
-- an app window tells the taskbar to select that window's slot (the window
-- may already be focused, in which case Hyprland emits no focus event).
-- The bind is non-consuming and only enabled while the tray is selected.
---------------------------------------------------------------------------
local function vec(v)
    if type(v) ~= "table" then return nil end
    local x, y = v.x or v[1], v.y or v[2]
    if x == nil or y == nil then return nil end
    return x, y
end

local function window_contains(w, px, py)
    local x, y = vec(w.at)
    local ww, wh = vec(w.size)
    if not (x and ww) then return false end
    return px >= x and px < x + ww and py >= y and py < y + wh
end

local function window_at_cursor()
    local cx, cy = vec(hl.get_cursor_pos and hl.get_cursor_pos())
    if not cx then return nil end
    local mon = hl.get_monitor_at_cursor and hl.get_monitor_at_cursor()
    local visible = {}
    if mon then
        if mon.active_workspace then visible[mon.active_workspace.id] = true end
        if mon.active_special_workspace then visible[mon.active_special_workspace.id] = true end
    end
    local function eligible(w)
        if not w or w.hidden or w.mapped == false then return false end
        local ws = w.workspace and w.workspace.id
        if mon and not visible[ws] then return false end
        return window_contains(w, cx, cy)
    end
    -- The focused window is on top of anything it overlaps; then floats.
    local active = hl.get_active_window and hl.get_active_window()
    if eligible(active) then return active end
    local tiled = nil
    for _, w in ipairs(hl.get_windows and hl.get_windows() or {}) do
        if eligible(w) then
            if w.floating then return w end
            tiled = tiled or w
        end
    end
    return tiled
end

local function on_tray_click()
    pcall(function()
        local w = window_at_cursor()
        local addr = w and w.address and tostring(w.address):lower()
        if addr and addr:match("^0x%x+$") then
            os.execute(string.format("omarchy-shell -q mik.open-clients trayClickOff %s >/dev/null 2>&1 &", addr))
        end
    end)
end

local tray_click_bind = nil
pcall(function()
    tray_click_bind = hl.bind("mouse:272", on_tray_click, {
        non_consuming = true,
        description = "Taskbar: select clicked window's slot when the tray is selected",
    })
    if tray_click_bind then tray_click_bind:set_enabled(false) end
end)

function M.set_tray_click_watch(on)
    if not tray_click_bind then return end
    pcall(function() tray_click_bind:set_enabled(on and true or false) end)
end

function M.tray_click_watch_enabled()
    return tray_click_bind ~= nil and tray_click_bind:is_enabled()
end

M._on_tray_click = on_tray_click
M._state = S -- for debugging: hyprctl repl 'return require("splitstack")._state'
return M
