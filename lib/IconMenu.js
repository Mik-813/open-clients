.pragma library

// Only one candidate search runs at a time and only the latest one counts: a
// menu that was closed or opened for another client never gets old results.
function newSearch() {
  return { wanted: null, running: null }
}

// Returns the request to start now, or null while an older one is still running.
function want(search, request) {
  search.wanted = request
  if (search.running || !request) return null
  search.running = request
  return request
}

// Called when the running request ended. `candidates` is null if it failed.
function finish(search, raw) {
  var current = search.running === search.wanted
  search.running = null
  if (current) {
    search.wanted = null
    return { current: true, candidates: parseCandidates(raw), next: null }
  }
  return { current: false, candidates: null, next: want(search, search.wanted) }
}

function parseCandidates(raw) {
  try {
    var candidates = JSON.parse(raw).candidates
    return Array.isArray(candidates) ? candidates : null
  } catch (error) {
    return null
  }
}

// Level with the clicked row, but moved up as far as needed to fit.
function menuTop(rowTop, menuHeight, availableHeight, margin) {
  return Math.round(Math.max(margin, Math.min(rowTop, availableHeight - menuHeight - margin)))
}

function movedIndex(index, step, count) {
  if (!count) return -1
  return Math.max(0, Math.min(count - 1, index + step))
}
