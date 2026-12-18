-- Hyprland keybindings for mik.open-clients and the splitstack layout.
-- Sourced from ~/.config/hypr/bindings.lua via `./run.sh setup`.

-- Prevent Omarchy's default workspace layout cyclers from re-creating
-- ~/.local/state/omarchy/workspace-layouts/*.lua with dwindle/floating/scrolling.
hl.unbind("SUPER + L")
hl.unbind("SUPER + ALT + L")
hl.unbind("XF86Display")

hl.unbind("SUPER + W")
o.bind("SUPER + W", "Close window", "omarchy-shell mik.open-clients closeActive")

hl.bind("SUPER + X", hl.dsp.layout("split"))
hl.bind("SUPER + Z", hl.dsp.layout("unsplit"))

-- Taskbar order navigation (skips empty slots and the pinned window).
hl.unbind("SUPER + Tab")
hl.unbind("SUPER + SHIFT + Tab")
o.bind("SUPER + Tab",         "Next window (taskbar order)",     "omarchy-shell mik.open-clients taskbarNext", { repeating = true })
o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", "omarchy-shell mik.open-clients taskbarPrev", { repeating = true })

-- Plain slot navigation: K/Up = slot above, J/Down = slot below (wraps).
hl.unbind("SUPER + UP")
hl.unbind("SUPER + DOWN")
o.bind("SUPER + UP",           "Slot above",                "omarchy-shell mik.open-clients cycleSlot -1",   { repeating = true })
o.bind("SUPER + DOWN",         "Slot below",                "omarchy-shell mik.open-clients cycleSlot 1",    { repeating = true })
o.bind("SUPER + SHIFT + UP",   "Move client to slot above", "omarchy-shell mik.open-clients moveActiveBy -1", { repeating = true })
o.bind("SUPER + SHIFT + DOWN", "Move client to slot below", "omarchy-shell mik.open-clients moveActiveBy 1",  { repeating = true })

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

-- Tray selection and actions (code:34 = "[", code:35 = "]", code:51 = "\", layout-independent).
hl.unbind("SUPER + code:34")
hl.unbind("SUPER + code:35")
hl.unbind("SUPER + code:51")
o.bind("SUPER + code:34", "Previous tray program", "omarchy-shell mik.open-clients trayPrev", { repeating = true })
o.bind("SUPER + code:35", "Next tray program",     "omarchy-shell mik.open-clients trayNext", { repeating = true })
o.bind("SUPER + code:51", "Open tray menu / activate / restore", "omarchy-shell mik.open-clients openTrayMenu")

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
  -- Tray and slot/taskbar navigation keep working while a tray menu is open.
  o.bind("SUPER + code:34", "Previous tray program", tray_step_from_menu("trayPrev"), { repeating = true })
  o.bind("SUPER + code:35", "Next tray program",     tray_step_from_menu("trayNext"), { repeating = true })
  hl.bind("SUPER + code:51", tray_menu_close, { description = "Tray menu: close" })
  o.bind("SUPER + 0", "Select tray slot", tray_step_from_menu("focusSlot 0"))
  o.bind("SUPER + Tab", "Next window (taskbar order)", tray_menu("taskbarNext"), { repeating = true })
  o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", tray_menu("taskbarPrev"), { repeating = true })
  for _, key in ipairs({ "UP", "K" }) do
    o.bind("SUPER + " .. key, "Slot above", tray_menu("cycleSlot -1"), { repeating = true })
  end
  for _, key in ipairs({ "DOWN", "J" }) do
    o.bind("SUPER + " .. key, "Slot below", tray_menu("cycleSlot 1"), { repeating = true })
  end
  for number = 1, 9 do
    o.bind("SUPER + " .. number, "Focus client slot " .. number, tray_menu("focusSlot " .. number))
  end
  hl.bind("Escape", tray_menu_close, { description = "Tray menu: close" })
  hl.bind("catchall", tray_menu_close)
end)

-- Vim-style navigation.
hl.unbind("SUPER + H")
hl.unbind("SUPER + J")
hl.unbind("SUPER + K")
hl.unbind("SUPER + LEFT")
hl.unbind("SUPER + RIGHT")

-- H/ALT+Left = back in focus history, L/ALT+Right = forward in focus history.
o.bind("SUPER + H",           "Focus history back",    "omarchy-shell mik.open-clients focusHistoryBack",    { repeating = true })
o.bind("SUPER + ALT + LEFT",  "Focus history back",    "omarchy-shell mik.open-clients focusHistoryBack",    { repeating = true })
o.bind("SUPER + L",           "Focus history forward", "omarchy-shell mik.open-clients focusHistoryForward", { repeating = true })
o.bind("SUPER + ALT + RIGHT", "Focus history forward", "omarchy-shell mik.open-clients focusHistoryForward", { repeating = true })

-- Left/Right = focus the nearest on-screen window on that side (any monitor).
-- Native directional focus also considers splitstack's parked windows, so it
-- can jump to unexpected places at screen edges.
local function on_screen(w, monitors)
  for _, m in ipairs(monitors) do
    if w.at.x + w.size.x > m.x and w.at.x < m.x + m.width
      and w.at.y + w.size.y > m.y and w.at.y < m.y + m.height then
      return true
    end
  end
end

local function focus_side(dir)
  return function()
    local cur = hl.get_active_window()
    local monitors = hl.get_monitors()
    local cx = cur and (cur.at.x + cur.size.x / 2)
    local cy = cur and (cur.at.y + cur.size.y / 2)
    if not cur then
      local m = hl.get_active_monitor and hl.get_active_monitor()
      if not m then return end
      cx, cy = m.x + m.width / 2, m.y + m.height / 2
    end
    local best, best_d
    for _, w in ipairs(hl.get_windows()) do
      if w.mapped and not w.hidden and w.workspace and w.workspace.visible
        and (not cur or w.address ~= cur.address) and on_screen(w, monitors) then
        local wx, wy = w.at.x + w.size.x / 2, w.at.y + w.size.y / 2
        local dx = (wx - cx) * dir
        if dx > 0 then
          local d = dx + math.abs(wy - cy) * 2
          if not best_d or d < best_d then best, best_d = w, d end
        end
      end
    end
    if best then hl.dispatch(hl.dsp.focus({ window = "address:" .. best.address })) end
  end
end

o.bind("SUPER + LEFT",  "Focus window on the left",  focus_side(-1), { repeating = true })
o.bind("SUPER + RIGHT", "Focus window on the right", focus_side(1),  { repeating = true })

-- Toggle the open-clients sidebar.
hl.unbind("SUPER + B")
o.bind("SUPER + B", "Toggle clients sidebar", "omarchy-shell mik.open-clients toggleSidebar")

-- Toggle visual snow overlay (code:48 = "'" key, layout-independent like Omarchy defaults).
hl.unbind("SUPER + code:48")
o.bind("SUPER + code:48", "Toggle visual snow", "omarchy-shell mik.open-clients toggleSnow")

-- J/K = plain slot below/above (mirror Up/Down).
o.bind("SUPER + K", "Slot above", "omarchy-shell mik.open-clients cycleSlot -1", { repeating = true })
o.bind("SUPER + J", "Slot below", "omarchy-shell mik.open-clients cycleSlot 1",  { repeating = true })

hl.unbind("SUPER + SHIFT + H")
hl.unbind("SUPER + SHIFT + J")
hl.unbind("SUPER + SHIFT + K")
hl.unbind("SUPER + SHIFT + L")
hl.unbind("SUPER + SHIFT + LEFT")
hl.unbind("SUPER + SHIFT + RIGHT")

-- SHIFT + J/K move the client between slots (with swap).
o.bind("SUPER + SHIFT + K", "Move client to slot above", "omarchy-shell mik.open-clients moveActiveBy -1", { repeating = true })
o.bind("SUPER + SHIFT + J", "Move client to slot below", "omarchy-shell mik.open-clients moveActiveBy 1",  { repeating = true })

-- SHIFT + Left/Right move the window to the monitor on that side.
o.bind("SUPER + SHIFT + LEFT",  "Move window to left monitor",  hl.dsp.window.move({ monitor = "l" }))
o.bind("SUPER + SHIFT + RIGHT", "Move window to right monitor", hl.dsp.window.move({ monitor = "r" }))
