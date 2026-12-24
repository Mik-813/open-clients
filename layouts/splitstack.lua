-- splitstack.lua — a "monocle + master" custom layout for Hyprland (Lua config, 0.55+)
--
--   * Default: every window fills the whole work area (monocle).
--   * toggle  (SUPER+Z): split if monocle, unsplit if split.
--   * split   (not split yet): a pane opens on the right and takes the focused
--             window. All the other windows stack on the left, each filling the left pane.
--   * split   (already split): focus the pinned (right) window.
--   * switch  (SUPER+Y): move focus between the stack and the pinned window.
--   * unsplit: back to full-screen monocle.
--   * With fewer than two windows the split always resolves by itself.
--
-- Register: require("splitstack") somewhere in hyprland.lua, then
--           hl.config({ general = { layout = "lua:splitstack" } })

local M = {}

local cfg = {
    ratio = 0.5,  -- width of the LEFT pane when split (0.1 .. 0.9)
}

-- While the desktop is shown, workspace N's stack waits on special:splitstack-N.
local HIDDEN_PREFIX = "special:splitstack-"
local function hidden_name(key) return HIDDEN_PREFIX .. string.format("%d", key) end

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
--   order = {ids},    window order, also the order of the stack's group
--   mru   = {ids},    most recently focused first (the taskbar pushes its focus
--                     history via the "history" message)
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

-- A group is a single layout target whose window is the current member, so the
-- other members are only reachable through the group itself.
local function members_of(w)
    if not w then return {} end
    local ok, members = pcall(function() return w.group and w.group.members end)
    if ok and type(members) == "table" and #members > 0 then return members end
    return { w }
end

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
            local ok, id = pcall(function()
                local ws = w.workspace
                if tostring(ws.name or ""):sub(1, #HIDDEN_PREFIX) ~= HIDDEN_PREFIX then return ws.id end
            end)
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

local function find_window(st, id)
    local addr = addr_for_id(st, id)
    return addr and hl.get_window and hl.get_window("address:" .. addr) or nil
end

local function hidden_window(key, st, id)
    local w = find_window(st, id)
    if w and w.workspace and w.workspace.name == hidden_name(key) then return w end
end

-- A config reload forgets the state, but the hidden windows are still there.
local function recover_hidden(key)
    local st = S[key]
    if not key or not hl.get_windows then return st end
    for _, hidden in ipairs(hl.get_windows()) do
        if hidden.workspace and hidden.workspace.name == hidden_name(key) then
            for _, w in ipairs(members_of(hidden)) do
                if not st then
                    st = state(key)
                    st.hidden_all, st.addr, st.id_to_addr = true, {}, {}
                end
                local id = win_id(w)
                if id ~= nil and not st.set[id] then
                    st.set[id] = true
                    st.order[#st.order + 1] = id
                    st.mru[#st.mru + 1] = id
                    st.addr[tostring(w.address):lower()] = id
                    st.id_to_addr[id] = tostring(w.address)
                end
            end
        end
    end
    return st
end

-- `ids` sorted by a list of addresses; unlisted windows follow in their
-- current relative order.
local function ranked(st, addresses, ids)
    local out, seen = {}, {}
    local function add(id)
        if id ~= nil and st.set[id] and not seen[id] then
            seen[id] = true
            out[#out + 1] = id
        end
    end
    for _, a in ipairs(addresses) do add(st.addr and st.addr[a:lower()]) end
    for _, id in ipairs(ids) do add(id) end
    return out
end

-- The taskbar's slot order per workspace. Kept because it can arrive before the
-- layout knows a window.
local slot_order = {}

-- The pinned window carries a tag, and a window rule on that tag colors its
-- border.
local SPLIT_TAG = "splitstack-split"

local function has_split_tag(w)
    if type(w.tags) ~= "table" then return false end
    for _, tag in ipairs(w.tags) do
        if tag == SPLIT_TAG then return true end
    end
    return false
end

-- A config reload (e.g. a theme change) forgets the state, but tags outlive it:
-- windows already tagged when this file loads were pinned before the reload.
local pinned_before = {}
pcall(function()
    for _, w in ipairs(hl.get_windows()) do
        local id = win_id(w)
        if id ~= nil and has_split_tag(w) then pinned_before[id] = true end
    end
end)

-- After a reload Hyprland hands the windows back one at a time, so the split
-- can only be restored once a second window is known.
local function restore_split(key, st, present)
    if st.split or next(pinned_before) == nil then return end
    for id in pairs(pinned_before) do
        local w = present[id] and present[id].window
        if w and has_split_tag(w) and not w.group then
            -- With the desktop shown, the rest of the stack is on the hidden workspace.
            recover_hidden(key)
            for _, other in ipairs(st.order) do
                local hidden = not present[other] and hidden_window(key, st, other)
                if hidden then
                    present[other] = { window = hidden }
                    st.hidden_all = true
                end
            end
            if #st.order >= 2 then
                st.split, st.right = true, id
                pinned_before[id] = nil
            end
            return
        end
    end
end

---------------------------------------------------------------------------
-- Reconcile state with the live target list, auto-resolve the split.
---------------------------------------------------------------------------
local function refresh(ctx, st, aid, key)
    local present = {}
    for _, t in ipairs(ctx.targets) do
        for _, w in ipairs(members_of(t.window)) do
            local id = win_id(w)
            if id ~= nil then present[id] = { window = w, target = t } end
        end
    end

    -- Windows hidden with the desktop shown are still part of the stack.
    for _, id in ipairs(st.order) do
        local w = not present[id] and hidden_window(key, st, id)
        if w then present[id] = { window = w } end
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
        for _, w in ipairs(members_of(t.window)) do
            local id = win_id(w)
            if id ~= nil and not st.set[id] then
                st.set[id] = true
                st.order[#st.order + 1] = id
                touch(st, id)
                fresh[#fresh + 1] = id
            end
        end
    end

    if slot_order[key] then st.order = ranked(st, slot_order[key], st.order) end

    -- A map-time recalculate still reports the PREVIOUS window as active, so
    -- only trust `aid` on passes that did not add a window.
    -- A newly opened window must be visible even if the desktop was shown.
    if #fresh > 0 then st.hidden_all = false end

    local trust_active = (#fresh == 0 and aid ~= nil and present[aid] ~= nil)
    if trust_active then touch(st, aid) end

    -- Fewer than two windows: the split always resolves.
    local had_split = st.split
    local old_addr = st.right_address
    restore_split(key, st, present)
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
            -- A whole group can arrive at once: keep showing its current member.
            local shown = target_id(present[fresh[i]].target)
            if in_stack(shown) then st.top = shown; break end
        end
    elseif trust_active and in_stack(aid) then
        -- Only command handlers pass `aid`: during ordinary relayouts the active
        -- window can lag, and window.active is authoritative for focus changes.
        st.top = aid
    end
    if st.top == nil or not present[st.top] or not in_stack(st.top) then
        st.top = first_mru(st, in_stack)
    end

    return present
end

---------------------------------------------------------------------------
-- Grouping. Each pane's stack is one Hyprland group: a single tile whose
-- inactive members are hidden and take no input. Changing a group recalculates
-- the layout synchronously, so it always happens outside layout callbacks, and
-- `syncing` keeps those half-done passes from touching the state.
---------------------------------------------------------------------------
local syncing = false

local function same(a, b) return a ~= nil and b ~= nil and win_id(a) == win_id(b) end

local function live_window(key, st, id)
    local w = find_window(st, id)
    if w and not w.floating and w.workspace and w.workspace.id == key then return w end
end

-- The stack's windows in order, the one to show, and the pinned window.
local function stack_windows(key, st)
    local wins, top = {}, nil
    for _, id in ipairs(st.order) do
        local w = not (st.split and id == st.right) and live_window(key, st, id)
        if w then
            wins[#wins + 1] = w
            if id == st.top then top = w end
        end
    end
    local right = st.split and st.right and live_window(key, st, st.right) or nil
    return wins, top or wins[1], right
end

local function in_order(group, wins)
    if not group or group.size ~= #wins then return false end
    for i, m in ipairs(group.members) do
        if not same(m, wins[i]) then return false end
    end
    return true
end

-- Windows whose tag is wrong: untagged pinned window of workspace `key`, or
-- stale tags anywhere, except on workspaces that may still restore their split.
local function wrongly_tagged(key)
    local out = {}
    if not hl.get_windows or not hl.dsp.window.tag then return out end
    local pinned = {}
    for _, st in pairs(S) do
        if st.split and st.right ~= nil then pinned[st.right] = true end
    end
    for _, w in ipairs(hl.get_windows()) do
        local id = win_id(w)
        local tagged = has_split_tag(w)
        local waiting = id ~= nil and pinned_before[id] and w.workspace and w.workspace.id ~= key
        if tagged and not waiting and not (id ~= nil and pinned[id]) then
            out[#out + 1] = { window = w, want = false }
        elseif not tagged and id ~= nil and S[key] and S[key].split and id == S[key].right then
            out[#out + 1] = { window = w, want = true }
        end
    end
    return out
end

local function sync_split_tags(key, want)
    for _, t in ipairs(wrongly_tagged(key)) do
        if t.want == want then
            local id = win_id(t.window)
            if id ~= nil and pinned_before[id] then
                pinned_before[id] = nil
                sync_pinned()
            end
            hl.dispatch(hl.dsp.window.tag({
                tag = (want and "+" or "-") .. SPLIT_TAG, window = "address:" .. t.window.address,
            }))
        end
    end
end

local function in_sync(key, st)
    if #wrongly_tagged(key) > 0 then return false end
    local wins, top, right = stack_windows(key, st)
    if st.hidden_all then return #wins == 0 end
    for _, id in ipairs(st.order) do
        if hidden_window(key, st, id) then return false end
    end
    if right and right.group then return false end
    if #wins < 2 then return true end
    return in_order(top.group, wins) and same(top.group.current, top)
end

local function ungroup(w)
    if w and w.group then w.group:remove(w) end
end

local function build_group(wins, top)
    local others, group = {}, nil
    for _, w in ipairs(wins) do
        if not same(w, top) then
            others[#others + 1] = w
            group = group or w.group
        end
    end
    -- group:add() shows the added window and takes focus along if the shown one
    -- had it. With the visible window out of the group nothing else can receive
    -- focus, and adding it back last makes it the shown one again.
    ungroup(top)
    if not group then
        hl.dispatch(hl.dsp.group.toggle({ window = "address:" .. others[1].address }))
        group = others[1].group
    end
    if not group then return end
    if group.locked then
        hl.dispatch(hl.dsp.group.lock({ action = "off", window = "address:" .. group.current.address }))
    end
    local function put(w, i)
        if same(group.members[i], w) then return end
        ungroup(w)
        group:add(w, math.min(i, group.size + 1))
    end
    for i, w in ipairs(others) do put(w, i) end
    for i, w in ipairs(wins) do
        if same(w, top) then put(w, i) end
    end
end

-- Moving one member takes its whole group along, so look each window up again.
local function move_stack(key, st)
    local find = st.hidden_all and live_window or hidden_window
    local target = st.hidden_all and hidden_name(key) or string.format("%d", key)
    local gone = not st.hidden_all and hl.get_workspace and not hl.get_workspace(key)
    local moved = false
    for _, id in ipairs(st.order) do
        local pinned = st.hidden_all and st.split and id == st.right
        local w = not pinned and find(key, st, id)
        if w then
            if st.hidden_all or not st.monitor then st.monitor = w.monitor and w.monitor.name end
            moved = true
            hl.dispatch(hl.dsp.window.move({ workspace = target, follow = false, window = "address:" .. w.address }))
        end
    end
    -- An emptied workspace is destroyed, and Hyprland recreates it on the focused
    -- monitor. The old monitor may be unplugged by now, so failing is fine.
    if gone and moved and st.monitor then
        pcall(function()
            hl.dispatch(hl.dsp.workspace.move({ workspace = target, monitor = st.monitor }))
        end)
    end
end

local function sync_group(key)
    local st = S[key]
    if not st or syncing then return end
    syncing = true
    -- Hyprland doesn't restyle hidden group members: untag before the window
    -- joins the group, tag after it left.
    pcall(sync_split_tags, key, false)
    pcall(function()
        if st.hidden_all and st.split and st.right then ungroup(live_window(key, st, st.right)) end
        move_stack(key, st)
        if st.hidden_all then return end
        local wins, top, right = stack_windows(key, st)
        ungroup(right)
        if #wins < 2 then return end
        if not in_order(top.group, wins) then
            build_group(wins, top)
        elseif not same(top.group.current, top) then
            for i, w in ipairs(wins) do
                if same(w, top) then
                    hl.dispatch(hl.dsp.group.active({ index = i, window = "address:" .. top.address }))
                end
            end
        end
    end)
    pcall(sync_split_tags, key, true)
    syncing = false
    if st.refocus then
        st.refocus = nil
        local w = live_window(key, st, st.top)
        if w then hl.dispatch(hl.dsp.focus({ window = "address:" .. w.address })) end
    end
end

local BUILTIN = { dwindle = true, master = true, monocle = true, scrolling = true }

-- False once the workspace has clearly been switched to another layout.
local function layout_is_ours(key)
    if not hl.get_workspace then return true end
    local ok, ws = pcall(hl.get_workspace, key)
    if not ok then return false end
    if not ws then
        -- An emptied workspace is destroyed, but its hidden stack must come back.
        local st = S[key]
        for _, id in ipairs(st and st.order or {}) do
            if hidden_window(key, st, id) then return true end
        end
        return false
    end
    local okl, tl = pcall(function() return ws.tiled_layout end)
    if not okl or type(tl) ~= "string" or tl == "" then return true end
    if tl:find("splitstack", 1, true) then return true end
    return not (BUILTIN[tl] or tl:sub(1, 4) == "lua:")
end

-- Special workspaces (negative ids, e.g. the tray) hold unrelated windows.
local pending = {}
local function request_group_sync(key)
    if key < 1 or pending[key] or syncing or not hl.timer then return end
    pending[key] = true
    hl.timer(function()
        pending[key] = nil
        if layout_is_ours(key) then
            sync_group(key)
        else
            S[key] = nil
            pcall(sync_split_tags, key, false)
        end
    end, { timeout = 1, type = "oneshot" })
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
        local in_right = st.split and id ~= nil and id == st.right and not t.window.group

        if in_right then
            t:place(box(a.x + lw, a.y, a.w - lw, a.h))
        elseif st.split then
            t:place(box(a.x, a.y, lw, a.h))
        else
            t:place(box(a.x, a.y, a.w, a.h))
        end
    end
end

---------------------------------------------------------------------------
-- Layout messages: hl.dsp.layout("<msg>")
---------------------------------------------------------------------------

-- "history <ws> <addr>...": the taskbar's focus history, most recent first.
-- It becomes the MRU used to pick the window shown after the visible one
-- closes. Unknown windows keep their relative order.
local function set_history(arg)
    local words = {}
    for w in arg:gmatch("%S+") do words[#words + 1] = w end
    local key = tonumber(table.remove(words, 1))
    local st = key ~= nil and S[key] or nil
    if not st then return end
    st.mru = ranked(st, words, st.mru)
end

local function on_message(ctx, msg)
    local head, rest = tostring(msg):match("^%s*(%S+)%s*(.-)%s*$")
    if head == "history" then return set_history(rest) end
    local key = ws_key(ctx)
    if key == nil then return end
    local st = state(key)
    local aid = active_id(ctx)
    local cmd, arg = tostring(msg):match("^%s*(%S+)%s*(.-)%s*$")

    local present = refresh(ctx, st, aid, key)

    if cmd == "toggle" then
        cmd = st.split and "unsplit" or "split"
    elseif cmd == "switch" then
        cmd, arg = "focus", (st.split and aid == st.right) and "l" or "r"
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
            -- focus the last used stack window instead of keeping focus on the pinned one
            st.top = first_mru(st, function(id) return id ~= st.right end)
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
        -- "visible none": hide the stack so the bare desktop shows.
        -- "visible <addr>": bring the stack back.
        if arg == "none" or arg == "" then
            st.hidden_all = true
        else
            st.hidden_all = false
        end
        request_group_sync(key)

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
        if not syncing then
            refresh(ctx, st, nil, key)
            if not in_sync(key, st) then request_group_sync(key) end
        end
        place_all(ctx, st)
    end,
    layout_msg = on_message,
})

-- A window that joins the focused group on its own gives the layout no new
-- target, so its first focus event is what makes it known here.
local function adopt(w, id)
    local st = w.workspace and S[w.workspace.id]
    if not st or w.floating or st.set[id] or not w.address then return end
    st.set[id] = true
    st.order[#st.order + 1] = id
    st.addr[tostring(w.address):lower()] = id
    st.id_to_addr[id] = tostring(w.address)
    st.hidden_all = false
end

hl.on("window.active", function(w)
    if syncing then return end
    pcall(function()
        local id = win_id(w)
        if id == nil then return end
        adopt(w, id)
        local name = w.workspace and tostring(w.workspace.name or "") or ""
        if name:sub(1, #HIDDEN_PREFIX) == HIDDEN_PREFIX then
            recover_hidden(tonumber(name:sub(#HIDDEN_PREFIX + 1)))
        end
        for key, st in pairs(S) do
            if st.set[id] then
                touch(st, id)
                if not (st.split and id == st.right) then
                    st.top = id
                    -- An app activated a hidden window: bring the stack back in place.
                    if st.hidden_all then st.hidden_all, st.refocus = false, true end
                end
                request_group_sync(key)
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
        elseif is_top then
            st.top = first_mru(st, function(c) return not (st.split and c == st.right) end)
        end
        request_group_sync(target_key)
    end)
end)

-- Taskbar entry point: the window addresses of a workspace in slot order. The
-- taskbar slots decide the order and the group follows, never the reverse.
function M.set_order(ws, addresses)
    local key = tonumber(ws)
    if not key then return end
    local words = {}
    for w in tostring(addresses or ""):gmatch("%S+") do words[#words + 1] = w end
    slot_order[key] = words
    local st = S[key]
    if not st then return end
    st.order = ranked(st, words, st.order)
    if not in_sync(key, st) then request_group_sync(key) end
end

-- Taskbar entry point: the border color ("rrggbb") of the focused split window.
local split_color = nil
function M.set_split_color(hex)
    hex = tostring(hex or ""):lower()
    if hex == split_color or #hex ~= 6 or hex:find("%X") then return end
    split_color = hex
    hl.window_rule({
        name = SPLIT_TAG, match = { tag = SPLIT_TAG }, border_color = "rgb(" .. hex .. ")",
    })
end

-- Taskbar entry point: show the desktop ("none") or the given window on a
-- specific workspace. Unlike hl.dsp.layout(), which always targets the focused
-- monitor, this works for any workspace, so a panel on another monitor can't
-- disturb the focused one.
function M.set_visible(ws, arg)
    local key = tonumber(ws)
    local st = recover_hidden(key)
    if not st then return end
    arg = tostring(arg or ""):lower()
    if arg == "none" or arg == "" then
        st.hidden_all = true
    else
        st.hidden_all = false
        local id = st.addr and st.addr[arg]
        if id ~= nil and not (st.split and id == st.right) then st.top = id end
    end
    sync_group(key)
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
-- Moving a grouped window to another workspace moves its whole group, so call
-- this right before moving a single window. Defaults to the active window.
---------------------------------------------------------------------------
function M.ungroup(address)
    pcall(function()
        if address then ungroup(hl.get_window("address:" .. address))
        else ungroup(hl.get_active_window()) end
    end)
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
        if w.group and not same(w.group.current, w) then return false end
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
