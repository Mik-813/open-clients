.pragma library

// Browser-style focus history: `entries` (oldest first, each address once) and
// a `cursor`. Navigating back/forward only moves the cursor; a regular focus
// drops everything after the cursor and appends the focused address.

function normalize(value) {
  var s = String(value || "").trim().toLowerCase()
  if (!s) return ""
  return s.indexOf("0x") === 0 ? s : "0x" + s
}

function empty() { return { entries: [], cursor: -1 } }

function current(history) {
  if (!history || history.cursor < 0) return ""
  return history.entries[history.cursor] || ""
}

function record(history, address) {
  var target = normalize(address)
  var h = history || empty()
  if (!target || current(h) === target) return h
  var entries = h.entries.slice(0, h.cursor + 1).filter(function(entry) { return entry !== target })
  entries.push(target)
  return { entries: entries, cursor: entries.length - 1 }
}

function step(history, direction) {
  var h = history || empty()
  if (!h.entries.length) return { history: h, address: "" }
  var cursor = h.cursor + (direction < 0 ? -1 : 1)
  if (cursor < 0 || cursor >= h.entries.length) return { history: h, address: "" }
  var next = { entries: h.entries, cursor: cursor }
  return { history: next, address: next.entries[cursor] }
}

// Most recently focused first; the order windows are arranged in.
function order(history) {
  return (history && history.entries ? history.entries : []).slice().reverse()
}

function remove(history, address) {
  var target = normalize(address)
  var h = history || empty()
  var index = h.entries.indexOf(target)
  if (index < 0) return h
  var entries = h.entries.slice()
  entries.splice(index, 1)
  var cursor = h.cursor
  if (index <= cursor) cursor -= 1
  if (cursor < 0 && entries.length) cursor = 0
  return { entries: entries, cursor: Math.min(cursor, entries.length - 1) }
}
