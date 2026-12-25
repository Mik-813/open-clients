.pragma library

var DEFAULTS = { intensity: 0.12, grain: 2, fps: 24, mono: true }
var LIMITS = { intensity: [0.02, 0.5], grain: [1, 6], fps: [5, 60] }

function normalizeBool(value) {
  if (typeof value === "string") {
    var lowered = value.trim().toLowerCase()
    return !(lowered === "false" || lowered === "0" || lowered === "off" || lowered === "no" || lowered === "color" || lowered === "colour")
  }
  return !!value
}

function normalizeValue(key, value) {
  if (key === "mono") return normalizeBool(value)
  var limits = LIMITS[key]
  if (!limits) return undefined
  var n = Number(value)
  if (isNaN(n)) return undefined
  n = Math.max(limits[0], Math.min(limits[1], n))
  return key === "intensity" ? Math.round(n * 1000) / 1000 : Math.round(n)
}

// Parse persisted visual snow tuning. Startup always begins with snow enabled
// regardless of any legacy "enabled": false field in snow.json.
function parseState(raw) {
  var parsed
  try { parsed = JSON.parse(String(raw || "{}")) } catch (e) { parsed = {} }
  if (!parsed || typeof parsed !== "object") parsed = {}

  var settings = {}
  for (var k in DEFAULTS) {
    var v = parsed[k] !== undefined ? normalizeValue(k, parsed[k]) : undefined
    settings[k] = v === undefined ? DEFAULTS[k] : v
  }
  return { enabled: true, settings: settings }
}

// Persist tuning parameters only so a mid-session toggle off never disables
// snow on the next shell startup.
function serializeSettings(settings) {
  var data = {}
  var src = settings || {}
  for (var k in DEFAULTS) {
    var v = src[k] !== undefined ? normalizeValue(k, src[k]) : undefined
    data[k] = v === undefined ? DEFAULTS[k] : v
  }
  return JSON.stringify(data, null, 2) + "\n"
}

function luaString(value) {
  return "'" + String(value).replace(/\\/g, "\\\\").replace(/'/g, "\\'").replace(/\n/g, "\\n") + "'"
}

// Hyprland dispatcher that hands the tuning to layouts/visual-snow.lua,
// loading the module on first use.
function luaSetCall(modulePath, settings) {
  var s = JSON.parse(serializeSettings(settings))
  return "function() (package.loaded['open-clients.visual-snow'] or dofile(" + luaString(modulePath) + ")).set({ "
    + "intensity = " + s.intensity + ", grain = " + s.grain + ", fps = " + s.fps + ", mono = " + s.mono + " }) end"
}
