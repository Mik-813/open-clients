.pragma library

// Level with the clicked row, but moved up as far as needed to fit.
function top(rowTop, popupHeight, availableHeight, margin) {
  return Math.round(Math.max(margin, Math.min(rowTop, availableHeight - popupHeight - margin)))
}

function movedIndex(index, step, count) {
  if (!count) return -1
  return Math.max(0, Math.min(count - 1, index + step))
}

function visibleOptions(options, subject) {
  return options.filter(function(option) { return !option.visible || option.visible(subject) })
}
