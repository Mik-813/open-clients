.pragma library

// Level with the clicked row, but moved up as far as needed to fit. `rowTop` is
// inside the dock, which keeps `dockGap` from the top and bottom of the screen.
function top(rowTop, popupHeight, dockHeight, margin, dockGap) {
  var screenHeight = dockHeight + 2 * dockGap
  return Math.round(Math.max(margin, Math.min(rowTop + dockGap, screenHeight - popupHeight - margin)))
}

function movedIndex(index, step, count) {
  if (!count) return -1
  return Math.max(0, Math.min(count - 1, index + step))
}

function visibleOptions(options, subject) {
  return options.filter(function(option) { return !option.visible || option.visible(subject) })
}
