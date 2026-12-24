const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/SplitColor.js", `file://${__dirname}/`), "utf8")
const S = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), S)

const color = (h) => ({
  r: parseInt(h.slice(0, 2), 16) / 255,
  g: parseInt(h.slice(2, 4), 16) / 255,
  b: parseInt(h.slice(4, 6), 16) / 255,
})
const opposite = (h) => S.hex(S.opposite(color(h)))

test("the accent's hue is turned half way around", () => {
  assert.equal(opposite("7aa2f7"), "f7cf7a")
  assert.equal(opposite("ff0000"), "00ffff")
  assert.equal(opposite(opposite("9ece6a")), "9ece6a")
})

test("an accent without a hue falls back to yellow", () => {
  for (const grey of ["cacccc", "000000", "ffffff"]) assert.equal(opposite(grey), "e0af68")
})
