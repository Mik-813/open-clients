-- Visual snow as Hyprland's final screen shader.
-- Hyprland copies frames for screenshots and screen shares before this shader
-- runs, so captures stay clean while the display shows the noise.
--
-- The shader is active only while the shell has a ticker surface open (see
-- components/VisualSnow.qml). Hiding snow, or the shell exiting or crashing,
-- closes the tickers and puts the previous options back.

local M = { NAMESPACE = "mik-visual-snow" }

local settings = nil
local previous = nil

local function shader_path()
  local runtime = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
  return runtime .. "/hypr/" .. (os.getenv("HYPRLAND_INSTANCE_SIGNATURE") or "") .. "/open-clients-snow.glsl"
end

-- os.setlocale can turn the decimal point into a comma, which GLSL rejects.
local function float(n)
  return (string.format("%.4f", n):gsub(",", "."))
end

function M.shader(opts, monitors)
  local scales = {}
  for _, m in ipairs(monitors) do
    scales[#scales + 1] = string.format("    if (wl_output == %d) return %s;", m.id, float(m.scale))
  end
  local noise = opts.mono and "vec3(hash(vec3(cell, t)))"
    or "vec3(hash(vec3(cell, t)), hash(vec3(cell + 17.0, t)), hash(vec3(cell + 43.0, t)))"
  return table.concat({
    "#version 300 es",
    "precision highp float;",
    "in vec2 v_texcoord;",
    "uniform sampler2D tex;",
    "uniform float time;",
    "uniform int wl_output;",
    "layout(location = 0) out vec4 fragColor;",
    "float hash(vec3 p) {",
    "    p = fract(p * vec3(0.1031, 0.1030, 0.0973));",
    "    p += dot(p, p.yzx + 33.33);",
    "    return fract((p.x + p.y) * p.z);",
    "}",
    "float scale() {",
    table.concat(scales, "\n"),
    "    return 1.0;",
    "}",
    "void main() {",
    "    vec4 content = texture(tex, v_texcoord);",
    "    vec2 cell = floor(gl_FragCoord.xy / (scale() * " .. float(math.max(opts.grain, 1)) .. "));",
    "    float t = mod(floor(time * " .. float(opts.fps) .. "), 4096.0);",
    "    fragColor = vec4(mix(content.rgb, " .. noise .. ", " .. float(opts.intensity) .. "), content.a);",
    "}",
    "",
  }, "\n")
end

local function ticker_open(closing)
  for _, layer in ipairs(hl.get_layers()) do
    if layer.namespace == M.NAMESPACE and layer.mapped and not (closing and layer.address == closing.address) then
      return true
    end
  end
  return false
end

local function apply()
  local path = shader_path()
  local file = io.open(path, "w")
  if not file then return end
  file:write(M.shader(settings, hl.get_monitors()))
  file:close()

  if not previous then
    previous = {
      shader = hl.get_config("decoration.screen_shader") or "",
      damage = hl.get_config("debug.damage_tracking"),
    }
  end
  -- Hyprland animates `time` only with damage tracking off, and warns otherwise.
  hl.config({ debug = { damage_tracking = 0 }, decoration = { screen_shader = path } })
end

local function restore()
  if not previous then return end
  local saved = previous
  previous = nil
  -- Leave alone anything that was changed by someone else in the meantime.
  if hl.get_config("decoration.screen_shader") == shader_path() then
    hl.config({ decoration = { screen_shader = saved.shader } })
  end
  if hl.get_config("debug.damage_tracking") == 0 then
    hl.config({ debug = { damage_tracking = saved.damage } })
  end
end

local function refresh(closing)
  if settings and ticker_open(closing) then apply() else restore() end
end

function M.set(opts)
  settings = opts
  refresh()
end

hl.on("layer.opened", function(layer)
  if layer.namespace == M.NAMESPACE and not previous then refresh() end
end)
hl.on("layer.closed", function(layer)
  if layer.namespace == M.NAMESPACE and not ticker_open(layer) then restore() end
end)
hl.on("monitor.layout_changed", function()
  if previous then refresh() end
end)

package.loaded["open-clients.visual-snow"] = M
return M
