const assert = require("node:assert/strict")
const fs = require("node:fs")
const test = require("node:test")
const vm = require("node:vm")

const source = fs.readFileSync(new URL("../lib/FocusHistory.js", `file://${__dirname}/`), "utf8")
const H = {}
vm.runInNewContext(source.replace(/^\.pragma library\s*/, ""), H)
const plain = (v) => JSON.parse(JSON.stringify(v))

function build(...addresses) {
  return addresses.reduce((h, a) => H.record(h, a), H.empty())
}

test("record appends focused clients and dedupes", () => {
  const h = build("0xa", "0xb", "0xa", "0xc")
  assert.deepEqual(plain(h), { entries: ["0xb", "0xa", "0xc"], cursor: 2 })
})

test("record ignores refocusing the current entry", () => {
  const h = build("0xa", "0xb")
  assert.equal(H.record(h, "0xB"), h)
})

test("back and forward walk the history without changing it", () => {
  let h = build("0xa", "0xb", "0xc")
  let r = H.step(h, -1); assert.equal(r.address, "0xb"); h = r.history
  r = H.step(h, -1); assert.equal(r.address, "0xa"); h = r.history
  r = H.step(h, -1); assert.equal(r.address, ""); assert.equal(r.history, h)
  r = H.step(h, 1); assert.equal(r.address, "0xb"); h = r.history
  r = H.step(h, 1); assert.equal(r.address, "0xc"); h = r.history
  r = H.step(h, 1); assert.equal(r.address, "")
  assert.deepEqual(plain(h.entries), ["0xa", "0xb", "0xc"])
})

test("a regular focus after going back drops the forward branch", () => {
  let h = build("0xa", "0xb", "0xc")
  h = H.step(h, -1).history
  h = H.step(h, -1).history
  h = H.record(h, "0xd")
  assert.deepEqual(plain(h), { entries: ["0xa", "0xd"], cursor: 1 })
})

test("remove keeps the cursor on the same entry", () => {
  let h = build("0xa", "0xb", "0xc")
  h = H.step(h, -1).history
  assert.deepEqual(plain(H.remove(h, "0xa")), { entries: ["0xb", "0xc"], cursor: 0 })
  assert.deepEqual(plain(H.remove(h, "0xc")), { entries: ["0xa", "0xb"], cursor: 1 })
  assert.deepEqual(plain(H.remove(h, "0xb")), { entries: ["0xa", "0xc"], cursor: 0 })
  assert.deepEqual(plain(H.remove(build("0xa"), "0xa")), { entries: [], cursor: -1 })
})

test("addresses are normalized", () => {
  const h = build("55AB", "0x55ab")
  assert.deepEqual(plain(h.entries), ["0x55ab"])
})

test("order lists most recently focused first, independent of the cursor", () => {
  let h = build("0xa", "0xb", "0xc")
  assert.deepEqual(plain(H.order(h)), ["0xc", "0xb", "0xa"])
  h = H.step(h, -1).history
  assert.deepEqual(plain(H.order(h)), ["0xc", "0xb", "0xa"])
  assert.deepEqual(plain(H.order(H.empty())), [])
})
