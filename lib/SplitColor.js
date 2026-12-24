.pragma library

// The color marking the split window: the theme accent with its hue turned half
// way around the color wheel. Colors are { r, g, b } in 0..1.

// Used when the accent is too grey to have an opposite.
var FALLBACK = { r: 0xe0 / 255, g: 0xaf / 255, b: 0x68 / 255 }
var MIN_SATURATION = 0.12

function opposite(c) {
  var max = Math.max(c.r, c.g, c.b), min = Math.min(c.r, c.g, c.b)
  var sum = max + min
  var span = 1 - Math.abs(sum - 1)
  if (span <= 0 || (max - min) / span < MIN_SATURATION) return FALLBACK
  // Mirroring each channel within its range turns the hue by 180 degrees and
  // keeps saturation and lightness.
  return { r: sum - c.r, g: sum - c.g, b: sum - c.b }
}

function hex(c) {
  return [c.r, c.g, c.b].map(function(v) {
    var s = Math.round(Math.max(0, Math.min(1, v)) * 255).toString(16)
    return s.length < 2 ? "0" + s : s
  }).join("")
}
