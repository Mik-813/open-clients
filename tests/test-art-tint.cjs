const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/ArtTint.js", `file://${__dirname}/`), "utf8")
const T = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), T)

const rgb = (r, g, b) => ({ r, g, b })
const grey = (v) => rgb(v, v, v)
const bg = rgb(0.055, 0.066, 0.072)
// Light theme: dark text on a light surface.
const lightBg = grey(0.93)
const darkText = grey(0.1)
const lightText = rgb(0.663, 0.694, 0.839)
const targetLum = T.luminance(grey(0.634))
const shown = (art, b) => T.luminance(T.composite(art, lightBg, b.tint, b.lift))
const plain = (o) => ({ tint: o.tint, lift: o.lift })
const near = (a, b, tol, msg) => assert.ok(Math.abs(a - b) <= tol, `${msg}: ${a} vs ${b}`)

// Quantizer output for a near-black cover the default target was tuned on.
const darkCover = [rgb(0, 0, 0), rgb(0.004, 0, 0), rgb(0.012, 0.012, 0.004), rgb(0.027, 0.027, 0.012),
  rgb(0.051, 0.043, 0.024), rgb(0.098, 0.071, 0.039), rgb(0.208, 0.18, 0.145), rgb(0.541, 0.467, 0.392)]

test("light themes wash dark and mid covers up to the target lightness", () => {
  for (const cover of [[grey(0)], darkCover, [grey(0.2)], [rgb(0.3, 0.1, 0.4)]]) {
    near(shown(T.average(cover), T.backdropFor(cover, lightBg, darkText)), targetLum, 0.005, JSON.stringify(cover))
  }
})

test("light themes leave covers that are already light enough unwashed", () => {
  for (const cover of [[grey(0.8)], [grey(1)]]) {
    const b = T.backdropFor(cover, lightBg, darkText)
    assert.equal(b.lift, 0)
    assert.ok(shown(T.average(cover), b) >= targetLum)
  }
})

test("lighter covers get less wash", () => {
  const black = T.backdropFor([grey(0)], lightBg, darkText)
  const mid = T.backdropFor([grey(0.5)], lightBg, darkText)
  assert.ok(mid.lift < black.lift)
})

test("no colours yet behaves like a black cover", () => {
  assert.deepEqual(plain(T.backdropFor([], lightBg, darkText)), plain(T.backdropFor([grey(0)], lightBg, darkText)))
  assert.deepEqual(plain(T.backdropFor(null, lightBg, darkText)), plain(T.backdropFor([grey(0)], lightBg, darkText)))
})

test("results are clamped to the limits", () => {
  assert.deepEqual(plain(T.backdropFor([grey(0)], lightBg, darkText, { target: 1 })), { tint: 0.45, lift: 0.85 })
  assert.deepEqual(plain(T.backdropFor([grey(1)], lightBg, darkText, { target: 0 })), { tint: 0.95, lift: 0 })
})

test("the target is tunable", () => {
  const b = T.backdropFor([grey(0)], lightBg, darkText, { target: 0.8 })
  near(shown(grey(0), b), T.luminance(grey(0.8)), 0.005, "target 0.8")
})

test("dark themes get no white wash", () => {
  for (const cover of [[grey(0)], darkCover, [grey(0.5)], [grey(1)]]) {
    assert.equal(T.backdropFor(cover, bg, lightText).lift, 0)
  }
})

test("dark themes keep the minimum tint on dark covers", () => {
  assert.equal(T.backdropFor(darkCover, bg, lightText).tint, 0.45)
  assert.equal(T.backdropFor([], bg, lightText).tint, 0.45)
})

test("dark themes tint bright covers until the light text is readable", () => {
  const b = T.backdropFor([grey(1)], bg, lightText)
  assert.ok(b.tint > 0.45 && b.tint <= 0.95)
  const shownLum = T.luminance(T.composite(grey(1), bg, b.tint, 0))
  near((T.luminance(lightText) + 0.05) / (shownLum + 0.05), 4.5, 0.05, "contrast")
})
