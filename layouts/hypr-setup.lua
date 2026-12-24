-- Hyprland layout enforcement for mik.open-clients.
-- Sourced from ~/.config/hypr/hyprland.lua AFTER require("default.hypr.toggles")
-- so Omarchy's workspace-layout state cannot silently replace lua:splitstack.

local config_home = os.getenv("XDG_CONFIG_HOME")
  or (os.getenv("HOME") .. "/.config")
local plugin_dir = config_home .. "/omarchy/plugins/mik.open-clients"

-- Load splitstack exactly once even if ~/.config/hypr/looknfeel.lua already
-- required it via ~/.config/hypr/splitstack.lua.
if not package.loaded["splitstack"] then
  package.loaded["splitstack"] = dofile(plugin_dir .. "/layouts/splitstack.lua")
end

hl.config({
  general = {
    layout = "lua:splitstack",
  },
  -- Each pane's stack is one group, so the tab bar would only repeat the taskbar.
  group = {
    auto_group = true,
    groupbar = {
      enabled = false,
    },
  },
})

hl.workspace_rule({ workspace = "1", layout = "lua:splitstack" })
hl.workspace_rule({ workspace = "name:1", layout = "lua:splitstack" })
