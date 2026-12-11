.pragma library

// Finds the Hyprland window an MPRIS player is playing in. Returns null when
// it can't tell (e.g. several browser windows and the music tab is in the
// background), so the caller does nothing instead of guessing.

// Separators: ASCII punctuation plus dashes, quotes, guillemets, bullets.
var SEPARATORS = /[\s!-\/:-@\[-`{-~\u00a0\u00ab\u00b7\u00bb\u2010-\u2027\u2030-\u205e\u3000-\u3003\u300c-\u300f]+/g

function normalizeTitle(value) {
  return String(value || "").toLowerCase().replace(SEPARATORS, " ").trim()
}

function words(value) {
  var s = normalizeTitle(value)
  return s ? s.split(" ") : []
}

function titleMatches(windowTitle, trackTitle) {
  var track = normalizeTitle(trackTitle)
  if (!track) return false
  var win = normalizeTitle(windowTitle)
  if ((" " + win + " ").indexOf(" " + track + " ") >= 0) return true
  var trackWords = words(trackTitle)
  if (trackWords.length < 2) return false
  var winWords = {}
  words(windowTitle).forEach(function(w) { winWords[w] = true })
  var hits = trackWords.filter(function(w) { return winWords[w] === true }).length
  return hits / trackWords.length >= 0.8
}

function pidFromBusName(busName) {
  var m = /\.instance_?(\d+)/.exec(String(busName || ""))
  return m ? Number(m[1]) : -1
}

function playerNames(player) {
  var bus = String(player.dbusName || "").replace(/^org\.mpris\.MediaPlayer2\./, "").split(".")[0]
  return [player.desktopEntry, player.identity, bus]
    .map(function(n) { return String(n || "").toLowerCase() })
    .filter(function(n) { return n !== "" })
}

function isCandidate(client, pid, names) {
  if (pid > 0 && Number(client.pid) === pid) return true
  var classes = [client.class, client.initialClass]
    .map(function(n) { return String(n || "").toLowerCase() })
    .filter(function(n) { return n !== "" })
  return names.some(function(n) {
    return classes.some(function(c) { return c === n || c.indexOf(n) >= 0 })
  })
}

// player: { dbusName, desktopEntry, identity, trackTitle }
// clients: [{ address, pid, class, initialClass, title }]
function pick(player, clients) {
  if (!player) return null
  var pid = pidFromBusName(player.dbusName)
  var names = playerNames(player)
  var candidates = (clients || []).filter(function(c) { return isCandidate(c, pid, names) })
  if (candidates.length === 1) return candidates[0]
  var matching = candidates.filter(function(c) { return titleMatches(c.title, player.trackTitle) })
  return matching.length === 1 ? matching[0] : null
}
