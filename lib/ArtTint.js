.pragma library

// Picks how the blurred artwork behind the media player is toned so the band
// always lands on the same lightness, whatever the cover. The QML stacks two
// layers on the artwork: a tint toward the sidebar background, then a white
// wash. Dark covers get more wash; covers already lighter than the target get
// no wash and a stronger tint instead.
// Dark themes (background darker than the text) skip the wash entirely: the
// cover is only tinted, as far as needed for the light text to stay readable.

var DEFAULTS = { target: 0.634, minTint: 0.45, maxTint: 0.95, maxLift: 0.85, minContrast: 4.5 }
var WHITE = { r: 1, g: 1, b: 1 }
var BLACK = { r: 0, g: 0, b: 0 }

function channel(c) { return c <= 0.03928 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4) }

function luminance(c) { return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b) }

// Colour c covered by `over` at opacity t.
function mix(c, over, t) {
  return { r: c.r + (over.r - c.r) * t, g: c.g + (over.g - c.g) * t, b: c.b + (over.b - c.b) * t }
}

function average(colors) {
  var sum = { r: 0, g: 0, b: 0 }, n = 0
  if (colors) for (var i = 0; i < colors.length; i++) {
    var c = colors[i]
    if (!c) continue
    sum.r += c.r; sum.g += c.g; sum.b += c.b; n++
  }
  return n ? { r: sum.r / n, g: sum.g / n, b: sum.b / n } : null
}

function composite(art, background, tint, lift) { return mix(mix(art, background, tint), WHITE, lift) }

// x in [lo, hi] where the monotonic f(x) is closest to target.
function solve(f, lo, hi, target) {
  var flo = f(lo), fhi = f(hi)
  var rising = fhi >= flo
  if (rising ? target <= flo : target >= flo) return lo
  if (rising ? target >= fhi : target <= fhi) return hi
  for (var i = 0; i < 30; i++) {
    var mid = (lo + hi) / 2
    if ((f(mid) < target) === rising) lo = mid
    else hi = mid
  }
  return (lo + hi) / 2
}

function option(opts, key) { return opts && opts[key] !== undefined ? opts[key] : DEFAULTS[key] }
function round(x) { return Math.round(x * 1000) / 1000 }

function isDark(background, foreground) { return luminance(background) < luminance(foreground) }

// colors: sampled artwork colours ({r,g,b} in 0..1, e.g. ColorQuantizer.colors).
// opts.target is an sRGB grey level (0..1), used in light themes. Returns { tint, lift }.
// With no colours yet it assumes a black cover.
function backdropFor(colors, background, foreground, opts) {
  var minTint = option(opts, "minTint"), maxTint = option(opts, "maxTint"), maxLift = option(opts, "maxLift")
  var art = average(colors) || BLACK
  var bg = background || BLACK
  var tint

  if (foreground && isDark(bg, foreground)) {
    // Darkest backdrop luminance that still gives minContrast against the text.
    var ceiling = (luminance(foreground) + 0.05) / option(opts, "minContrast") - 0.05
    tint = solve(function(t) { return luminance(composite(art, bg, t, 0)) }, minTint, maxTint, ceiling)
    if (luminance(composite(art, bg, minTint, 0)) <= ceiling) tint = minTint
    return { tint: round(tint), lift: 0 }
  }

  var target = luminance({ r: option(opts, "target"), g: option(opts, "target"), b: option(opts, "target") })

  if (luminance(composite(art, bg, minTint, 0)) < target) {
    var lift = solve(function(l) { return luminance(composite(art, bg, minTint, l)) }, 0, maxLift, target)
    return { tint: minTint, lift: round(lift) }
  }
  tint = solve(function(t) { return luminance(composite(art, bg, t, 0)) }, minTint, maxTint, target)
  return { tint: round(tint), lift: 0 }
}
