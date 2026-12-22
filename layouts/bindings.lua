-- Hyprland keybindings for mik.open-clients and the splitstack layout.
-- Sourced from ~/.config/hypr/bindings.lua via `./run.sh setup`.

-- Prevent Omarchy's default workspace layout cyclers from re-creating
-- ~/.local/state/omarchy/workspace-layouts/*.lua with dwindle/floating/scrolling.
hl.unbind("SUPER + L")
hl.unbind("SUPER + ALT + L")
hl.unbind("XF86Display")

hl.unbind("SUPER + W")
o.bind("SUPER + W", "Close window", "omarchy-shell mik.open-clients closeActive")

-- Splitstack: Z toggles the split, Y focuses the pinned window.
hl.unbind("SUPER + Z")
hl.unbind("SUPER + Y")
o.bind("SUPER + Z", "Toggle split (pin / unpin)", hl.dsp.layout("toggle"))
o.bind("SUPER + Y", "Focus pinned window",        hl.dsp.layout("focuspinned"))

-- Taskbar order navigation (skips empty slots and the pinned window).
hl.unbind("SUPER + Tab")
hl.unbind("SUPER + SHIFT + Tab")
o.bind("SUPER + Tab",         "Next window (taskbar order)",     "omarchy-shell mik.open-clients taskbarNext", { repeating = true })
o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", "omarchy-shell mik.open-clients taskbarPrev", { repeating = true })

for slot = 1, 10 do
  local number = slot % 10

  local key = "code:" .. tostring(slot + 9)
  hl.unbind("SUPER + " .. key)
  hl.unbind("SUPER + SHIFT + " .. key)
  hl.unbind("SUPER + SHIFT + ALT + " .. key)
  hl.unbind("SUPER + CTRL + " .. key)

  o.bind("SUPER + CTRL + " .. key, "Switch to workspace " .. slot, hl.dsp.focus({ workspace = tostring(slot) }))
  o.bind("SUPER + CTRL + SHIFT + " .. key, "Move window to workspace " .. slot, hl.dsp.window.move({ workspace = tostring(slot) }))
  o.bind("SUPER + CTRL + SHIFT + ALT + " .. key, "Move window silently to workspace " .. slot, hl.dsp.window.move({ workspace = tostring(slot), follow = false }))

  hl.unbind("SUPER + " .. number)

  o.bind(
    "SUPER + " .. number,
    number == 0 and "Select tray slot" or "Focus client slot " .. number,
    "omarchy-shell mik.open-clients focusSlot " .. number
  )
  o.bind(
    "SUPER + SHIFT + " .. number,
    number == 0 and "Send focused window to tray" or "Move focused client to slot " .. number,
    "omarchy-shell mik.open-clients moveActiveToSlot " .. number
  )
end

-- Plain-key navigation (H/L = tray, J/K = slots, SHIFT + H/L = focus
-- history, SHIFT + J/K = move client, [ ] = monitors, \ = tray menu).
-- code:34 = "[", code:35 = "]", code:51 = "\", layout-independent.
for _, key in ipairs({ "H", "J", "K", "L", "code:34", "code:35", "code:51" }) do
  hl.unbind("SUPER + " .. key)
  hl.unbind("SUPER + SHIFT + " .. key)
end

local function focus_monitor(dir)
  return hl.dsp.focus({ monitor = dir })
end

-- Hyprland focus history (focus_history_id 0 = active window). The first
-- press snapshots the history; further presses step through that snapshot
-- (wrapping) while the focused window is still the one we last jumped to.
-- Back from a fresh snapshot = previous window, forward = oldest window.
local history = { list = nil, index = 0, address = nil }

local function focus_history(step)
  return function()
    local cur = hl.get_active_window()
    if not (history.list and cur and cur.address == history.address) then
      local list = {}
      for _, w in ipairs(hl.get_windows()) do
        local special = w.workspace and w.workspace.id and w.workspace.id < 0
        if w.mapped and not w.hidden and not special and w.focus_history_id and w.focus_history_id >= 0 then
          list[#list + 1] = w
        end
      end
      table.sort(list, function(a, b) return a.focus_history_id < b.focus_history_id end)
      history.list, history.index = list, 1
    end
    local n = #history.list
    if n < 2 then return end
    history.index = (history.index - 1 + step) % n + 1
    local target = history.list[history.index]
    history.address = target.address
    hl.dispatch(hl.dsp.focus({ window = "address:" .. target.address }))
  end
end

o.bind("SUPER + code:34", "Focus previous monitor", focus_monitor("-1"))
o.bind("SUPER + code:35", "Focus next monitor",     focus_monitor("+1"))
o.bind("SUPER + code:51", "Open tray menu / activate / restore", "omarchy-shell mik.open-clients openTrayMenu")
o.bind("SUPER + H", "Previous tray program", "omarchy-shell mik.open-clients trayPrev", { repeating = true })
o.bind("SUPER + L", "Next tray program",     "omarchy-shell mik.open-clients trayNext", { repeating = true })
o.bind("SUPER + K", "Slot above",            "omarchy-shell mik.open-clients cycleSlot -1", { repeating = true })
o.bind("SUPER + J", "Slot below",            "omarchy-shell mik.open-clients cycleSlot 1",  { repeating = true })
o.bind("SUPER + SHIFT + H", "Focus history back",    focus_history(1),  { repeating = true })
o.bind("SUPER + SHIFT + L", "Focus history forward", focus_history(-1), { repeating = true })
o.bind("SUPER + SHIFT + K", "Move client to slot above", "omarchy-shell mik.open-clients moveActiveBy -1", { repeating = true })
o.bind("SUPER + SHIFT + J", "Move client to slot below", "omarchy-shell mik.open-clients moveActiveBy 1",  { repeating = true })

-- The shell enters the tray-menu submap while a tray menu is open and resets
-- it when it closes.
local function tray_menu(method)
  return "omarchy-shell -q mik.open-clients " .. method
end

-- Leave the submap from Lua too, so keys never get stuck if the shell is down.
local function tray_menu_close()
  hl.dispatch(hl.dsp.submap("reset"))
  hl.exec_cmd(tray_menu("trayMenuClose"))
end

local function tray_step_from_menu(method)
  return function()
    hl.dispatch(hl.dsp.submap("reset"))
    hl.exec_cmd(tray_menu(method))
  end
end

local function monitor_from_menu(dir)
  return function()
    tray_menu_close()
    hl.dispatch(focus_monitor(dir))
  end
end

hl.define_submap("tray-menu", function()
  for _, key in ipairs({ "Down", "J" }) do
    o.bind(key, "Tray menu: next item", tray_menu("trayMenuMove 1"), { repeating = true })
  end
  for _, key in ipairs({ "Up", "K" }) do
    o.bind(key, "Tray menu: previous item", tray_menu("trayMenuMove -1"), { repeating = true })
  end
  for _, key in ipairs({ "Return", "KP_Enter", "Right", "L", "Space" }) do
    o.bind(key, "Tray menu: activate / open submenu", tray_menu("trayMenuActivate"))
  end
  for _, key in ipairs({ "Left", "H", "BackSpace" }) do
    o.bind(key, "Tray menu: back / close", tray_menu("trayMenuBack"))
  end
  -- Tray, monitor and slot/taskbar navigation keep working while a tray menu is open.
  o.bind("SUPER + H", "Previous tray program", tray_step_from_menu("trayPrev"), { repeating = true })
  o.bind("SUPER + L", "Next tray program",     tray_step_from_menu("trayNext"), { repeating = true })
  hl.bind("SUPER + code:34", monitor_from_menu("-1"), { description = "Focus previous monitor" })
  hl.bind("SUPER + code:35", monitor_from_menu("+1"), { description = "Focus next monitor" })
  hl.bind("SUPER + code:51", tray_menu_close, { description = "Tray menu: close" })
  o.bind("SUPER + 0", "Select tray slot", tray_step_from_menu("focusSlot 0"))
  o.bind("SUPER + Tab", "Next window (taskbar order)", tray_menu("taskbarNext"), { repeating = true })
  o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", tray_menu("taskbarPrev"), { repeating = true })
  o.bind("SUPER + K", "Slot above", tray_menu("cycleSlot -1"), { repeating = true })
  o.bind("SUPER + J", "Slot below", tray_menu("cycleSlot 1"),  { repeating = true })
  for number = 1, 9 do
    o.bind("SUPER + " .. number, "Focus client slot " .. number, tray_menu("focusSlot " .. number))
  end
  hl.bind("Escape", tray_menu_close, { description = "Tray menu: close" })
  hl.bind("catchall", tray_menu_close)
end)

-- Toggle the open-clients sidebar.
hl.unbind("SUPER + B")
o.bind("SUPER + B", "Toggle clients sidebar", "omarchy-shell mik.open-clients toggleSidebar")

-- Toggle visual snow overlay (code:48 = "'" key, layout-independent like Omarchy defaults).
hl.unbind("SUPER + code:48")
o.bind("SUPER + code:48", "Toggle visual snow", "omarchy-shell mik.open-clients toggleSnow")
