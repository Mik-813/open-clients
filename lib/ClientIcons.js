.pragma library

var pendingLaunches = []
var PENDING_LAUNCH_TTL_MS = 15000
var MAX_PENDING_LAUNCHES = 32

var BARE_TERMINAL_CLASSES = [
  "foot", "footclient", "alacritty", "kitty", "ghostty",
  "com.mitchellh.ghostty", "wezterm", "org.wezfurlong.wezterm",
  "konsole", "gnome-terminal", "xfce4-terminal", "xterm", "urxvt", "st"
]

// Same key as client_key in scripts/client-icons.py.
function clientKey(client) {
  if (!client) return ""
  var cls = String(client.class || "").trim()
  var initCls = String(client.initialClass || "").trim()
  return cls || initCls ? cls + "|" + initCls : ""
}

function sanitizeString(value, maxLen) {
  var s = String(value === undefined || value === null ? "" : value).trim()
  if (maxLen && s.length > maxLen) s = s.slice(0, maxLen)
  return s
}

// Cached icon of a client, or null.
// What to call the app of `client` in the interface.
function clientName(client) {
  return client ? String(client.class || client.initialClass || client.title || "") : ""
}

function iconEntry(icons, client) {
  var key = clientKey(client)
  if (!key) return null
  if (Object.prototype.hasOwnProperty.call(icons, key)) return icons[key]
  // openwindow does not report the initialClass, so accept a unique icon of the same class.
  if (!client.provisional) return null
  var matches = Object.keys(icons).filter(function(other) {
    return other.indexOf(String(client.class || "").trim() + "|") === 0
  })
  return matches.length === 1 ? icons[matches[0]] : null
}

function imageUrl(entry) {
  if (!entry || !entry.image) return ""
  return "file://" + String(entry.image).split("/").map(encodeURIComponent).join("/")
}

// Icons after a search for `requests` found `found`. A refresh outdates the automatic icons
// it did not search for (their windows were closed, or opened meanwhile). They stay visible
// until they are searched too.
function mergeIcons(icons, found, requests, refresh) {
  var searched = ({})
  requests.forEach(function(request) { searched[clientKey(request)] = true })
  var next = ({})
  for (var key in icons) {
    var entry = icons[key]
    var outdated = entry.outdated || refresh && entry.kind !== "picked"
    if (outdated && searched[key]) continue
    next[key] = outdated ? Object.assign({}, entry, { outdated: true }) : entry
  }
  return Object.assign(next, found)
}

// What the finder looks at.
function searchRequest(client, launcher) {
  var request = {
    class: String(client.class || ""),
    initialClass: String(client.initialClass || ""),
    title: String(client.title || ""),
    initialTitle: String(client.initialTitle || "")
  }
  if (launcher) request.launcher = { icon: launcher.icon || "", iconFile: launcher.iconFile || "" }
  return request
}

// Punctuation, symbols, private-use icons and emoji. Listed by range because the QML
// engine accepts \p{L} but never matches it.
var TITLE_SYMBOLS = /(?:[\u0000-\u002f\u003a-\u0040\u005b-\u0060\u007b-\u00a9\u00ab-\u00b4\u00b6-\u00b9\u00bb-\u00bf\u00d7\u00f7\u2000-\u206f\u20a0-\u20ff\u2190-\u2bff\u3000-\u3004\u3008-\u3020\ue000-\uf8ff\ufe00-\ufe0f]|[\ud83c-\ud83e\udb80-\udbff][\udc00-\udfff])+/

function titleWords(title) {
  return String(title || "").split(TITLE_SYMBOLS).filter(Boolean).join(" ")
}

// Remembers what was searched, for searchDelay.
function searchRecord(request, now) {
  return {
    identity: JSON.stringify(Object.assign({}, request, { title: "" })),
    title: titleWords(request.title),
    time: now
  }
}

// Milliseconds until a client may be searched again: 0 is now, -1 is not needed.
// Only title changes have to wait, because titles can change all the time.
function searchDelay(previous, next, interval) {
  if (!previous || previous.identity !== next.identity) return 0
  if (previous.title === next.title) return -1
  var elapsed = next.time - previous.time
  return elapsed >= 0 && elapsed < interval ? interval - elapsed : 0
}

// Titles by address; returns `previous` itself when no title changed.
function updatedTitles(previous, clients, normalizeAddress) {
  var next = ({})
  var changed = Object.keys(previous).length !== clients.length
  clients.forEach(function(client) {
    var address = normalizeAddress(client.address)
    next[address] = String(client.title || "")
    if (previous[address] !== next[address]) changed = true
  })
  return changed ? next : previous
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
  pendingLaunches = []
}
