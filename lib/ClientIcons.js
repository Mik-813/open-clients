.pragma library

var iconCache = ({})
var fallbackKeys = ({})
var FALLBACK_NAME = "application-x-executable"

function sourceFor(client, entries, iconPath) {
  var key = String(client.class || "") + "|" + String(client.initialClass || "")
  if (!key || key === "|") key = String(client.address || "unknown")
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
  var key = String(client.class || "") + "|" + String(client.initialClass || "")
  if (iconCache[key] === source) iconCache[key] = croppedSource
}

function resolveIcon(value, iconPath) {
  var name = String(value || "").trim()
  if (!name) return ""
  if (name.charAt(0) === "/") return name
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
