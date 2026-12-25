-- Unit tests for visual-snow.lua: option handling and per-monitor grain
local config, layers, monitors, handlers

local function reset(shader, damage)
  config = { ["decoration.screen_shader"] = shader, ["debug.damage_tracking"] = damage }
  layers, handlers = {}, {}
  monitors = { { id = 0, scale = 1 }, { id = 3, scale = 1.25 } }
  _G.hl = {
    on = function(name, fn) handlers[name] = fn end,
    get_layers = function() return layers end,
    get_monitors = function() return monitors end,
    get_config = function(key) return config[key] end,
    config = function(tree)
      for section, values in pairs(tree) do
        for key, value in pairs(values) do config[section .. "." .. key] = value end
      end
    end,
  }
  return dofile("layouts/visual-snow.lua")
end

local written
local orig_open = io.open
io.open = function(path, mode)
  if mode ~= "w" then return orig_open(path, mode) end
  return { write = function(_, text) written = text end, close = function() end }
end

local OPTS = { intensity = 0.3, grain = 2, fps = 24, mono = true }
local function ticker(address)
  return { namespace = "mik-visual-snow", address = address, mapped = true }
end
local function expect(shader, damage, what)
  assert(config["decoration.screen_shader"] == shader, what .. ": shader " .. tostring(config["decoration.screen_shader"]))
  assert(config["debug.damage_tracking"] == damage, what .. ": damage " .. tostring(config["debug.damage_tracking"]))
end

-- Settings alone never switch snow on; the ticker surfaces do.
local M = reset("/user.glsl", 1)
M.set(OPTS)
expect("/user.glsl", 1, "no ticker")

local a, b = ticker("a"), ticker("b")
layers = { a }
handlers["layer.opened"](a)
assert(config["decoration.screen_shader"]:match("open%-clients%-snow%.glsl$"), "snow shader applied")
assert(config["debug.damage_tracking"] == 0, "damage tracking off")
assert(written:find("if (wl_output == 0) return 1.0000;", 1, true), "scale of first monitor")
assert(written:find("if (wl_output == 3) return 1.2500;", 1, true), "scale of second monitor")

-- Changing settings while on must not overwrite the remembered options.
layers = { a, b }
M.set({ intensity = 0.5, grain = 4, fps = 10, mono = false })
assert(written:find("0.5000), content.a", 1, true), "new intensity written")

monitors = { { id = 0, scale = 2 } }
handlers["monitor.layout_changed"]()
assert(written:find("if (wl_output == 0) return 2.0000;", 1, true), "scale change rewrites shader")

-- One monitor going away keeps snow on; the last ticker closing restores.
handlers["layer.closed"](b)
assert(config["debug.damage_tracking"] == 0, "still on with one ticker left")
layers = { a }
handlers["layer.closed"](a)
expect("/user.glsl", 1, "restored")

-- Options changed by someone else while snow was on are left alone.
M = reset("", 2)
layers = { a }
M.set(OPTS)
config["decoration.screen_shader"] = "/other.glsl"
handlers["layer.closed"](a)
expect("/other.glsl", 2, "foreign shader kept")

io.open = orig_open
print("visual-snow.lua tests passed")
