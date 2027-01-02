-- Hyprland keybindings for mik.open-clients and the splitstack layout.
-- Sourced from ~/.config/hypr/bindings.lua via `./run.sh setup`.

-- Prevent Omarchy's default workspace layout cyclers from re-creating
-- ~/.local/state/omarchy/workspace-layouts/*.lua with dwindle/floating/scrolling.
hl.unbind("SUPER + L")
hl.unbind("SUPER + ALT + L")
hl.unbind("XF86Display")

hl.unbind("SUPER + W")
o.bind("SUPER + W", "Close window", "omarchy-shell mik.open-clients closeActive")

-- Splitstack: Z toggles the split, Y switches between the stack and the split window.
hl.unbind("SUPER + Z")
hl.unbind("SUPER + Y")
o.bind("SUPER + Z", "Toggle split (pin / unpin)", hl.dsp.layout("toggle"))
o.bind("SUPER + Y", "Switch between stack and split", hl.dsp.layout("switch"))

-- Taskbar order navigation (skips empty slots and the pinned window).
hl.unbind("SUPER + Tab")
hl.unbind("SUPER + SHIFT + Tab")
o.bind("SUPER + Tab",         "Next window (taskbar order)",     "omarchy-shell mik.open-clients taskbarNext", { repeating = true })
o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", "omarchy-shell mik.open-clients taskbarPrev", { repeating = true })

-- Workspace numbers count within the focused display. Omarchy maps them to
-- Hyprland's global ids; versions without that feature get the global ids.
local workspaces = o.workspaces or {
  focus = function(slot) return hl.dsp.focus({ workspace = tostring(slot) }) end,
  move_window = function(slot, follow)
    return hl.dsp.window.move({ workspace = tostring(slot), follow = follow ~= false })
  end,
}

-- Moving one member of a hyprland group moves the whole group, so take the
-- active window out of its stack first.
local function move_single(dispatcher)
  return function()
    require("splitstack").ungroup()
    hl.dispatch(dispatcher)
  end
end

for slot = 1, 10 do
  local number = slot % 10

  local key = "code:" .. tostring(slot + 9)
  hl.unbind("SUPER + " .. key)
  hl.unbind("SUPER + SHIFT + " .. key)
  hl.unbind("SUPER + SHIFT + ALT + " .. key)
  hl.unbind("SUPER + CTRL + " .. key)

  o.bind("SUPER + CTRL + " .. key, "Switch to workspace " .. slot, workspaces.focus(slot))
  o.bind("SUPER + CTRL + SHIFT + " .. key, "Move window to workspace " .. slot, move_single(workspaces.move_window(slot)))
  o.bind("SUPER + CTRL + SHIFT + ALT + " .. key, "Move window silently to workspace " .. slot, move_single(workspaces.move_window(slot, false)))

  hl.unbind("SUPER + " .. number)

  if number ~= 0 then
    o.bind("SUPER + " .. number, "Focus client slot " .. number, "omarchy-shell mik.open-clients focusSlot " .. number)
  end
  o.bind(
    "SUPER + SHIFT + " .. number,
    number == 0 and "Send focused window to tray" or "Move focused client to slot " .. number,
    "omarchy-shell mik.open-clients moveActiveToSlot " .. number
  )
end

-- Plain-key navigation (H/L = tray, J/K = slots, SHIFT + H/L = move window
-- between monitors, SHIFT + J/K = move client, [ ] = monitors, \ = tray menu).
-- code:34 = "[", code:35 = "]", code:51 = "\", layout-independent.
for _, key in ipairs({ "H", "J", "K", "L", "code:34", "code:35", "code:51" }) do
  hl.unbind("SUPER + " .. key)
  hl.unbind("SUPER + SHIFT + " .. key)
end

local function focus_monitor(dir)
  return hl.dsp.focus({ monitor = dir })
end

-- Move the active window onto the active workspace of the previous / next
-- monitor and follow it there.
local function move_to_monitor(dir)
  return function()
    local window = hl.get_active_window()
    local target = hl.get_monitor(dir)
    local current = hl.get_active_monitor()
    if not (window and target and target.active_workspace) then return end
    if current and target.name == current.name then return end
    if window.workspace and window.workspace.id and window.workspace.id < 0 then return end
    require("splitstack").ungroup(window.address)
    hl.dispatch(hl.dsp.window.move({
      workspace = tostring(target.active_workspace.id),
      follow = true,
      window = "address:" .. window.address,
    }))
  end
end

o.bind("SUPER + H", "Focus previous monitor", focus_monitor("-1"))
o.bind("SUPER + L", "Focus next monitor",     focus_monitor("+1"))
o.bind("SUPER + code:34", "Previous tray program", "omarchy-shell mik.open-clients trayPrev", { repeating = true })
o.bind("SUPER + code:35", "Next tray program",     "omarchy-shell mik.open-clients trayNext", { repeating = true })
o.bind("SUPER + code:51", "Open tray menu / activate / restore", "omarchy-shell mik.open-clients openTrayMenu")
o.bind("SUPER + K", "Slot above",            "omarchy-shell mik.open-clients cycleSlot -1", { repeating = true })
o.bind("SUPER + J", "Slot below",            "omarchy-shell mik.open-clients cycleSlot 1",  { repeating = true })
o.bind("SUPER + SHIFT + H", "Move window to previous monitor", move_to_monitor("-1"))
o.bind("SUPER + SHIFT + L", "Move window to next monitor",     move_to_monitor("+1"))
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
  hl.bind("SUPER + H", monitor_from_menu("-1"), { description = "Focus previous monitor" })
  hl.bind("SUPER + L", monitor_from_menu("+1"), { description = "Focus next monitor" })
  o.bind("SUPER + code:34", "Previous tray program", tray_step_from_menu("trayPrev"), { repeating = true })
  o.bind("SUPER + code:35", "Next tray program",     tray_step_from_menu("trayNext"), { repeating = true })
  hl.bind("SUPER + code:51", tray_menu_close, { description = "Tray menu: close" })
  o.bind("SUPER + Tab", "Next window (taskbar order)", tray_menu("taskbarNext"), { repeating = true })
  o.bind("SUPER + SHIFT + Tab", "Previous window (taskbar order)", tray_menu("taskbarPrev"), { repeating = true })
  o.bind("SUPER + K", "Slot above", tray_menu("cycleSlot -1"), { repeating = true })
  o.bind("SUPER + J", "Slot below", tray_menu("cycleSlot 1"),  { repeating = true })
  for number = 1, 9 do
    o.bind("SUPER + " .. number, "Focus client slot " .. number, tray_menu("focusSlot " .. number))
  end
  o.bind("SUPER + period", "Taskbar settings", tray_menu("openSettings"))
  -- Submaps hide the global binds, so repeat Omarchy's notification bind too.
  o.bind("SUPER + comma", "Dismiss, invoke, or focus last notification", { ipc = "notifications.act" })
  o.bind("SUPER + comma", "Hide taskbar overlay", tray_menu("hideOverlay"))
  hl.bind("Escape", tray_menu_close, { description = "Tray menu: close" })
  -- catchall matches the mouse too, and would close the menu and swallow the
  -- click before it reaches a row. It only fires when no other bind matches, so
  -- claim the buttons and wheel here and pass them through to the popup.
  for _, key in ipairs({ "mouse:272", "mouse:273", "mouse:274", "mouse_up", "mouse_down", "mouse_left", "mouse_right" }) do
    hl.bind(key, function() end, { non_consuming = true })
  end
  hl.bind("catchall", tray_menu_close)
end)

-- Switch the taskbar between Full and Overlay (Hidden goes back to Full).
hl.unbind("SUPER + B")
o.bind("SUPER + B", "Toggle taskbar full / overlay", "omarchy-shell mik.open-clients toggleSidebar")

hl.unbind("SUPER + period")
o.bind("SUPER + period", "Taskbar settings", "omarchy-shell mik.open-clients openSettings")

-- Added next to Omarchy's own SUPER + comma notification bind, so no unbind.
o.bind("SUPER + comma", "Hide taskbar overlay", "omarchy-shell -q mik.open-clients hideOverlay")

-- Toggle visual snow (code:48 = "'" key, layout-independent like Omarchy defaults).
hl.unbind("SUPER + code:48")
o.bind("SUPER + code:48", "Toggle visual snow", "omarchy-shell mik.open-clients toggleSnow")
