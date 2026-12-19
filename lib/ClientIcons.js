.pragma library

var iconCache = ({})
var fallbackKeys = ({})
var desktopIcons = ({})
var croppedByKey = ({})
var brokenFiles = ({})
var pendingLaunches = []
var FALLBACK_NAME = "application-x-executable"
var PENDING_LAUNCH_TTL_MS = 15000
var MAX_PENDING_LAUNCHES = 32
var MAX_DESKTOP_ICONS = 2048

var BARE_TERMINAL_CLASSES = [
  "foot", "footclient", "alacritty", "kitty", "ghostty",
  "com.mitchellh.ghostty", "wezterm", "org.wezfurlong.wezterm",
  "konsole", "gnome-terminal", "xfce4-terminal", "xterm", "urxvt", "st"
]

function persistentKey(client) {
  if (typeof client === "string") {
    var raw = String(client).trim()
    return raw && raw !== "|" ? raw : ""
  }
  if (!client) return ""
  var cls = String(client.class || "").trim()
  var initCls = String(client.initialClass || "").trim()
  if (!cls && !initCls) return ""
  return cls + "|" + initCls
}

function makeKey(clientClass, initialClass) {
  return persistentKey({ class: clientClass, initialClass: initialClass })
}

function clientKey(client) {
  var pkey = persistentKey(client)
  if (pkey) return pkey
  return String((client && client.address) || "unknown")
}

function sanitizeString(value, maxLen) {
  var s = String(value === undefined || value === null ? "" : value).trim()
  if (maxLen && s.length > maxLen) s = s.slice(0, maxLen)
  return s
}

function findDesktopEntry(client, pkey) {
  if (pkey && Object.prototype.hasOwnProperty.call(desktopIcons, pkey))
    return desktopIcons[pkey]
  // During provisional openwindow events (before hyprctl returns real initialClass),
  // reuse a unique persisted entry matching the reported class to prevent flicker.
  if (client && client.provisional) {
    var cls = String(client.class || "").trim()
    if (cls) {
      var prefix = cls + "|"
      var match = null
      for (var k in desktopIcons) {
        if (!Object.prototype.hasOwnProperty.call(desktopIcons, k)) continue
        if (k.indexOf(prefix) === 0) {
          if (match) return null
          match = desktopIcons[k]
        }
      }
      return match
    }
  }
  return null
}

function resolveDesktopEntry(entry, iconPath) {
  if (!entry) return ""
  var icon = sanitizeString(entry.icon, 512)
  var iconFile = sanitizeString(entry.iconFile, 1024)

  if (icon) {
    if (icon.indexOf("file://") === 0 || icon.indexOf("image://") === 0) {
      var lp = localPath(icon)
      if (!lp || !brokenFiles[lp]) return icon
    } else if (icon.charAt(0) === "/") {
      if (!brokenFiles[icon]) return icon
    }
  }

  if (iconFile && !brokenFiles[iconFile]) return iconFile

  if (icon && typeof iconPath === "function") {
    var resolved = resolveIcon(icon, iconPath)
    if (resolved) return resolved
  }

  return ""
}

function getDesktopIcon(clientOrKey) {
  var pkey = persistentKey(clientOrKey)
  if (!pkey || !Object.prototype.hasOwnProperty.call(desktopIcons, pkey)) return null
  var entry = desktopIcons[pkey]
  return {
    icon: entry.icon,
    iconFile: entry.iconFile,
    desktopId: entry.desktopId,
    desktopPath: entry.desktopPath,
    updatedAt: entry.updatedAt
  }
}

function setDesktopIcon(clientOrKey, icon, meta) {
  var pkey = persistentKey(clientOrKey)
  var iconStr = sanitizeString(icon, 512)
  var iconFileStr = sanitizeString(meta && meta.iconFile, 1024)
  if (!pkey || (!iconStr && !iconFileStr)) return false

  if (!iconStr && iconFileStr) iconStr = iconFileStr
  if (!iconFileStr && iconStr.charAt(0) === "/") iconFileStr = iconStr

  var nextEntry = {
    icon: iconStr,
    iconFile: iconFileStr,
    desktopId: sanitizeString(meta && meta.desktopId, 256),
    desktopPath: sanitizeString(meta && meta.desktopPath, 1024),
    updatedAt: Number(meta && meta.updatedAt) || Date.now()
  }

  var prev = Object.prototype.hasOwnProperty.call(desktopIcons, pkey) ? desktopIcons[pkey] : null
  var changed = !prev ||
    prev.icon !== nextEntry.icon ||
    prev.iconFile !== nextEntry.iconFile ||
    prev.desktopId !== nextEntry.desktopId ||
    prev.desktopPath !== nextEntry.desktopPath

  desktopIcons[pkey] = nextEntry
  delete fallbackKeys[pkey]
  if (changed) {
    // Overwrite any previously cached or cropped icon for this client/InitClient.
    delete iconCache[pkey]
    delete croppedByKey[pkey]
  } else {
    // Still invalidate stale heuristic cache entries if they don't match the desktop icon.
    if (iconCache[pkey] && (!croppedByKey[pkey] || croppedByKey[pkey].cropped !== iconCache[pkey])) {
      delete iconCache[pkey]
    }
  }
  return changed
}

function clearDesktopIcon(clientOrKey) {
  var pkey = persistentKey(clientOrKey)
  if (!pkey || !Object.prototype.hasOwnProperty.call(desktopIcons, pkey)) return false
  delete desktopIcons[pkey]
  delete iconCache[pkey]
  delete croppedByKey[pkey]
  delete fallbackKeys[pkey]
  return true
}

function loadDesktopIcons(raw) {
  var parsed
  try {
    parsed = typeof raw === "string" ? JSON.parse(raw || "{}") : (raw || ({}))
  } catch (e) {
    return 0
  }
  var map = parsed && typeof parsed.icons === "object" && parsed.icons !== null ? parsed.icons : ({})
  var loaded = 0
  for (var key in map) {
    if (!Object.prototype.hasOwnProperty.call(map, key)) continue
    if (loaded >= MAX_DESKTOP_ICONS) break
    var pkey = persistentKey(key)
    if (!pkey) continue
    // Keep any in-memory entries already recorded during early startup before disk load completed.
    if (Object.prototype.hasOwnProperty.call(desktopIcons, pkey)) continue
    var item = map[key]
    if (!item || typeof item !== "object") continue
    var iconStr = sanitizeString(item.icon, 512)
    var iconFileStr = sanitizeString(item.iconFile, 1024)
    if (!iconStr && !iconFileStr) continue
    desktopIcons[pkey] = {
      icon: iconStr || iconFileStr,
      iconFile: iconFileStr || (iconStr.charAt(0) === "/" ? iconStr : ""),
      desktopId: sanitizeString(item.desktopId, 256),
      desktopPath: sanitizeString(item.desktopPath, 1024),
      updatedAt: Number(item.updatedAt) || 0
    }
    delete iconCache[pkey]
    delete croppedByKey[pkey]
    delete fallbackKeys[pkey]
    loaded++
  }
  return loaded
}

function exportDesktopIcons() {
  var keys = Object.keys(desktopIcons).sort()
  var iconsOut = ({})
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    var e = desktopIcons[k]
    iconsOut[k] = {
      icon: e.icon,
      iconFile: e.iconFile,
      desktopId: e.desktopId,
      desktopPath: e.desktopPath,
      updatedAt: e.updatedAt
    }
  }
  return JSON.stringify({ version: 1, icons: iconsOut }, null, 2) + "\n"
}

function desktopIconsSnapshot() {
  var out = ({})
  var keys = Object.keys(desktopIcons).sort()
  for (var i = 0; i < keys.length; i++) {
    var k = keys[i]
    out[k] = getDesktopIcon(k)
  }
  return out
}

function markBrokenFile(source) {
  var path = localPath(source) || sanitizeString(source, 1024)
  if (!path || path.charAt(0) !== "/") return false
  brokenFiles[path] = true
  for (var k in iconCache) {
    if (iconCache[k] === source || iconCache[k] === path) delete iconCache[k]
  }
  for (var ck in croppedByKey) {
    var rec = croppedByKey[ck]
    if (rec && (rec.source === source || rec.source === path || rec.cropped === source || rec.cropped === path))
      delete croppedByKey[ck]
  }
  return true
}

function sourceFor(client, entries, iconPath) {
  var pkey = persistentKey(client)
  var key = clientKey(client)

  var desktopEntry = findDesktopEntry(client, pkey)
  if (desktopEntry) {
    var desktopResolved = resolveDesktopEntry(desktopEntry, iconPath)
    if (desktopResolved) {
      delete fallbackKeys[key]
      var desktopCropped = croppedByKey[key]
      if (desktopCropped && desktopCropped.source === desktopResolved &&
          desktopCropped.cropped && !brokenFiles[desktopCropped.cropped]) {
        return cache(key, desktopCropped.cropped)
      }
      return cache(key, desktopResolved)
    }
  }

  if (iconCache[key] !== undefined && !fallbackKeys[key]) return iconCache[key]

  var rawCandidates = []
  function addRaw(val) {
    var s = String(val || "").trim()
    if (!s) return
    if (rawCandidates.indexOf(s) < 0) rawCandidates.push(s)
    var lower = s.toLowerCase()
    if (rawCandidates.indexOf(lower) < 0) rawCandidates.push(lower)
    var parts = s.split(/[ ._/-]+/).filter(Boolean)
    for (var p = 0; p < parts.length; p++) {
      var part = parts[p]
      if (rawCandidates.indexOf(part) < 0) rawCandidates.push(part)
      var plower = part.toLowerCase()
      if (rawCandidates.indexOf(plower) < 0) rawCandidates.push(plower)
    }
  }

  addRaw(client.class)
  addRaw(client.initialClass)
  addRaw(client.title)

  if (rawCandidates.some(function(v) { return v.toLowerCase() === "gemini" })) {
    if (rawCandidates.indexOf("google-gemini") < 0) rawCandidates.push("google-gemini")
  }

  var candidates = rawCandidates.map(normalizeIdentifier).filter(function(item, index, all) {
    return item && all.indexOf(item) === index
  })

  var bestIcon = ""
  var bestScore = Infinity
  for (var i = 0; i < entries.length; i++) {
    var entry = entries[i]
    if (!entry.icon) continue
    var identifiers = [entry.id, entry.name, entry.genericName, entry.icon]
    for (var j = 0; j < identifiers.length; j++) {
      var score = identifierMatchScore(identifiers[j], candidates)
      if (score < bestScore) {
        var resolved = resolveIcon(entry.icon, iconPath)
        if (resolved) {
          bestIcon = resolved
          bestScore = score
        }
      }
    }
  }
  if (bestIcon) {
    delete fallbackKeys[key]
    return cache(key, bestIcon)
  }

  for (var c = 0; c < rawCandidates.length; c++) {
    var icon = resolveIcon(rawCandidates[c], iconPath)
    if (icon) {
      delete fallbackKeys[key]
      return cache(key, icon)
    }
  }

  fallbackKeys[key] = true
  var fallback = iconPath(FALLBACK_NAME, true) || "image://icon/" + FALLBACK_NAME
  return cache(key, fallback)
}

function isFallback(icon, iconPath) {
  var fallback = iconPath(FALLBACK_NAME, true) || "image://icon/" + FALLBACK_NAME
  return icon === fallback
}

function iconNameVariations(value) {
  var name = String(value || "").trim()
  if (!name) return []
  var variants = [name, name.toLowerCase()]
  var parts = name.split(/[ ._-]+/).filter(Boolean)
  if (parts.length > 1) {
    for (var p = 0; p < parts.length; p++) variants.push(parts[p])
    variants.push(parts.join(""), parts.join("-"), parts.join("."))
  }
  return variants.map(normalizeIdentifier).filter(function(item, index, all) {
    return item && all.indexOf(item) === index
  })
}

function normalizeIdentifier(value) {
  return String(value || "").toLowerCase().replace(/\.desktop$/, "").replace(/[^a-z0-9]/g, "")
}

// Tokens too generic to identify an app on their own (e.g. "chrome-gemini.google.com__-Default"
// must not partially match "Google Maps"); they still count for exact matches.
var GENERIC_TOKENS = ["google", "chrome", "chromium", "browser", "default", "profile",
  "www", "com", "org", "net", "app", "apps", "web", "webapp"]

function identifierMatchScore(identifier, candidates) {
  var normalized = normalizeIdentifier(identifier)
  if (!normalized) return Infinity
  var score = Infinity
  candidates.forEach(function(candidate) {
    if (normalized === candidate) score = Math.min(score, normalized.length)
    else if (GENERIC_TOKENS.indexOf(candidate) < 0 &&
      normalized.length >= 4 && candidate.length >= 4 &&
      (normalized.indexOf(candidate) >= 0 || candidate.indexOf(normalized) >= 0))
      score = Math.min(score, normalized.length)
  })
  return score
}

function setCropped(client, source, croppedSource) {
  var key = clientKey(client)
  if (!key || !source || !croppedSource) return false
  if (iconCache[key] !== source) return false
  croppedByKey[key] = { source: source, cropped: croppedSource }
  iconCache[key] = croppedSource
  return true
}

// ---- Pending .desktop launch correlation & /proc attribution ----------------

function launchIdentifiers(launch) {
  var ids = []
  function add(val) {
    var s = sanitizeString(val, 256).toLowerCase()
    if (s && ids.indexOf(s) < 0) ids.push(s)
  }
  if (!launch) return ids
  if (Array.isArray(launch.startupWMClasses)) {
    for (var i = 0; i < launch.startupWMClasses.length; i++) add(launch.startupWMClasses[i])
  }
  add(launch.startupWMClass)
  add(launch.appId)
  return ids
}

function clientIdentifiers(client) {
  var ids = []
  function add(val) {
    var s = sanitizeString(val, 256).toLowerCase()
    if (s && ids.indexOf(s) < 0) ids.push(s)
  }
  if (!client) return ids
  add(client.class)
  add(client.initialClass)
  return ids
}

function matchesDesktopExact(client, launch) {
  var cids = clientIdentifiers(client)
  var lids = launchIdentifiers(launch)
  for (var i = 0; i < cids.length; i++) {
    if (lids.indexOf(cids[i]) >= 0) return true
  }
  return false
}

function matchesDesktopExec(client, launch) {
  var execBin = sanitizeString(launch && launch.execBin, 256).toLowerCase()
  if (!execBin) return false
  return clientIdentifiers(client).indexOf(execBin) >= 0
}

function isBareTerminalClient(client) {
  var cids = clientIdentifiers(client)
  for (var i = 0; i < cids.length; i++) {
    if (BARE_TERMINAL_CLASSES.indexOf(cids[i]) >= 0) return true
  }
  return false
}

function hasCategory(launch, categoryName) {
  var cats = launch && Array.isArray(launch.categories) ? launch.categories : []
  var target = String(categoryName || "").toLowerCase()
  for (var i = 0; i < cats.length; i++) {
    if (String(cats[i] || "").toLowerCase() === target) return true
  }
  return false
}

function isTerminalDesktop(launch) {
  if (!launch) return false
  if (launch.terminal) return true
  if (hasCategory(launch, "TerminalEmulator")) return true
  return isBareTerminalClient({ class: launch.startupWMClass, initialClass: launch.appId })
}

function isWebBrowserDesktop(launch) {
  return hasCategory(launch, "WebBrowser")
}

function isBrowserWebappClient(client) {
  var cids = clientIdentifiers(client)
  for (var i = 0; i < cids.length; i++) {
    if (/^(?:chrome|chromium|brave|msedge|vivaldi)-.+(?:-default|__)/.test(cids[i])) return true
  }
  return false
}

function prunePendingLaunches(now) {
  var ts = Number(now) || Date.now()
  var kept = []
  for (var i = 0; i < pendingLaunches.length; i++) {
    var item = pendingLaunches[i]
    if (ts - item.timestamp <= PENDING_LAUNCH_TTL_MS) kept.push(item)
  }
  if (kept.length > MAX_PENDING_LAUNCHES) {
    kept = kept.slice(kept.length - MAX_PENDING_LAUNCHES)
  }
  pendingLaunches = kept
}

function recordPendingLaunch(launch, now) {
  if (!launch) return false
  var icon = sanitizeString(launch.icon, 512)
  var iconFile = sanitizeString(launch.iconFile, 1024)
  if (!icon && !iconFile) return false
  var ts = Number(now) || Number(launch.timestamp) || Date.now()
  prunePendingLaunches(ts)

  var desktopPath = sanitizeString(launch.desktopPath, 1024)
  var record = {
    desktopId: sanitizeString(launch.desktopId, 256),
    desktopPath: desktopPath,
    name: sanitizeString(launch.name, 256),
    icon: icon || iconFile,
    iconFile: iconFile,
    startupWMClass: sanitizeString(launch.startupWMClass, 256),
    startupWMClasses: Array.isArray(launch.startupWMClasses) ? launch.startupWMClasses.slice() : [],
    appId: sanitizeString(launch.appId, 256),
    execBin: sanitizeString(launch.execBin, 256),
    terminal: Boolean(launch.terminal),
    categories: Array.isArray(launch.categories) ? launch.categories.slice() : [],
    source: sanitizeString(launch.source, 64),
    timestamp: ts,
    claimed: false
  }

  if (desktopPath) {
    pendingLaunches = pendingLaunches.filter(function(item) {
      return item.desktopPath !== desktopPath || item.claimed
    })
  }
  pendingLaunches.push(record)
  if (pendingLaunches.length > MAX_PENDING_LAUNCHES) {
    pendingLaunches = pendingLaunches.slice(pendingLaunches.length - MAX_PENDING_LAUNCHES)
  }
  return true
}

function findExactLaunchMatch(client, launch) {
  if (!client || !launch) return false
  if (isWebBrowserDesktop(launch) && isBrowserWebappClient(client)) return false
  if (matchesDesktopExact(client, launch)) return true
  if (matchesDesktopExec(client, launch)) return true
  return false
}

function matchPendingLaunch(client, now, consume) {
  if (!client) return null
  var ts = Number(now) || Date.now()
  var shouldConsume = consume !== false
  prunePendingLaunches(ts)
  if (!pendingLaunches.length) return null

  // Tier 1: exact StartupWMClass or --app-id match (newest first).
  for (var i = pendingLaunches.length - 1; i >= 0; i--) {
    var entry = pendingLaunches[i]
    if (matchesDesktopExact(client, entry)) {
      if (shouldConsume) entry.claimed = true
      return entry
    }
  }

  // Tier 1.5: exact non-generic Exec binary match (newest first).
  for (var j = pendingLaunches.length - 1; j >= 0; j--) {
    var execEntry = pendingLaunches[j]
    if (isWebBrowserDesktop(execEntry) && isBrowserWebappClient(client)) continue
    if (matchesDesktopExec(client, execEntry)) {
      if (shouldConsume) execEntry.claimed = true
      return execEntry
    }
  }

  // Tier 3: unclaimed fallback only for .desktop entries lacking StartupWMClass and appId.
  var bareTerminal = isBareTerminalClient(client)
  for (var k = pendingLaunches.length - 1; k >= 0; k--) {
    var fallbackEntry = pendingLaunches[k]
    if (fallbackEntry.claimed) continue
    if (launchIdentifiers(fallbackEntry).length > 0) continue
    if (bareTerminal && !isTerminalDesktop(fallbackEntry)) continue
    if (isWebBrowserDesktop(fallbackEntry) && isBrowserWebappClient(client)) continue
    if (shouldConsume) fallbackEntry.claimed = true
    return fallbackEntry
  }

  return null
}

function shouldAcceptPidAttribution(client, probe) {
  if (!client || !probe) return false
  if (!sanitizeString(probe.icon, 512) && !sanitizeString(probe.iconFile, 1024)) return false

  if (isWebBrowserDesktop(probe)) {
    if (isBrowserWebappClient(client)) return false
    if (launchIdentifiers(probe).length > 0 &&
        !matchesDesktopExact(client, probe) &&
        !matchesDesktopExec(client, probe)) {
      return false
    }
  }

  if (probe.directPid) {
    // Even for a direct launcher PID (e.g., browser main process hosting PWAs or a terminal
    // hosting a TUI whose --app-id overrides class), honor TerminalEmulator/WebBrowser guards.
    if (hasCategory(probe, "TerminalEmulator") && launchIdentifiers(probe).length > 0 &&
        !matchesDesktopExact(client, probe) && !isBareTerminalClient(client)) {
      return false
    }
    return true
  }

  if (probe.inheritedViaShellOrTerminal) {
    return matchesDesktopExact(client, probe)
  }

  if (hasCategory(probe, "TerminalEmulator")) {
    return matchesDesktopExact(client, probe) || isBareTerminalClient(client)
  }

  if (probe.launcherAlive) {
    if (matchesDesktopExact(client, probe) || matchesDesktopExec(client, probe) || probe.launcherSameComm)
      return true
    if (launchIdentifiers(probe).length > 0) return false
  }

  return true
}

function resetState() {
  iconCache = ({})
  fallbackKeys = ({})
  desktopIcons = ({})
  croppedByKey = ({})
  brokenFiles = ({})
  pendingLaunches = []
}

function resolveIcon(value, iconPath) {
  var name = String(value || "").trim()
  if (!name) return ""
  if (name.charAt(0) === "/") return brokenFiles[name] ? "" : name
  var basename = name.split("/").pop().replace(/\.[^.]+$/, "")
  var icon = iconPath(name, true)
  if (!icon && basename !== name) icon = iconPath(basename, true)
  return icon || ""
}

function cache(key, value) {
  iconCache[key] = value
  return value
}

function localPath(source) {
  source = String(source || "")
  if (source.indexOf("file://") === 0) return decodeURIComponent(source.slice(7))
  if (source.indexOf("image://icon/") === 0) return source
  return source.charAt(0) === "/" ? source : ""
}

function cachedPath(sourcePath, home) {
  var value = String(sourcePath)
  var hash = 2166136261
  for (var i = 0; i < value.length; i++)
    hash = Math.imul(hash ^ value.charCodeAt(i), 16777619)
  return String(home) + "/.cache/omarchy/open-clients/icons/" + (hash >>> 0).toString(16) + ".png"
}

function shouldCrop(sourcePath, home) {
  var prefix = String(home) + "/.cache/omarchy/open-clients/icons/"
  return Boolean(sourcePath) && sourcePath.charAt(0) === "/" && sourcePath.indexOf(prefix) !== 0
}

function cropCommand(sourcePath, home) {
  return [String(home) + "/.config/omarchy/plugins/mik.open-clients/scripts/crop-icon.py",
    sourcePath, cachedPath(sourcePath, home)]
}
